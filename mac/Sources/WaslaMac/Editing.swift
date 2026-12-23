import SwiftUI
import AppKit
import UniformTypeIdentifiers
import WaslaCore

/// Phone files open for editing. Every save goes back to the same place on the phone.
@MainActor @Observable final class Editing {
    private(set) var edits: [PhoneEdit] = []
    private(set) var status: [String: String] = [:]
    private(set) var opening = false
    var note = ""
    /// The file shown in Wasla's own text editor.
    var editor: PhoneEdit?
    var text = ""
    @ObservationIgnored private var savedText = ""
    @ObservationIgnored private var bom = false
    @ObservationIgnored private var seen: [String: String] = [:]
    @ObservationIgnored private var pending = Set<String>()
    private let server: Server
    private let store = EditStore()
    private let peer: () -> String?
    private let connected: () -> Bool
    private static let textLimit = 2 * 1024 * 1024
    init(server: Server, peer: @escaping () -> String?, connected: @escaping () -> Bool) {
        self.server = server; self.peer = peer; self.connected = connected
        Task { await reload() }
        // Another app saves whenever it likes: look every two seconds, and send once the file stops changing.
        Task { [weak self] in
            while let self {
                try? await Task.sleep(for: .seconds(2))
                await self.look()
            }
        }
    }
    private func reload() async { edits = await store.list() }
    private func signature(_ edit: PhoneEdit) -> String {
        let values = try? FileManager.default.attributesOfItem(atPath: store.file(edit).path)
        return "\(values?[.modificationDate] ?? "") \(values?[.size] ?? "")"
    }
    private func look() async {
        for edit in edits {
            let now = signature(edit)
            if let before = seen[edit.id], before != now { pending.insert(edit.id) }
            else if pending.contains(edit.id) && connected() { pending.remove(edit.id); await save(edit.id) }
            seen[edit.id] = now
        }
    }
    /// Work that could not be sent goes out when the phone is back.
    func reconnected() {
        Task {
            for edit in await store.list() where await store.changed(edit) { await save(edit.id) }
        }
    }
    func open(_ path: String) {
        guard !opening, let peer = peer() else { return }
        opening = true; note = "Copying \((path as NSString).lastPathComponent) from the phone…"
        Task {
            defer { opening = false }
            do {
                let edit = try await store.open(path, peer: peer, from: server)
                await reload(); seen[edit.id] = signature(edit); note = ""
                if await store.changed(edit) { status[edit.id] = "Has changes that are not on the phone yet" }
                show(edit)
            } catch { note = Self.message(error, saving: false) }
        }
    }
    /// Text opens inside Wasla; anything else in the Mac app for it, and saving there saves to the phone.
    func show(_ edit: PhoneEdit) {
        let url = store.file(edit)
        if let data = try? Data(contentsOf: url), data.count <= Self.textLimit, !data.contains(0), var string = String(data: data, encoding: .utf8) {
            bom = data.starts(with: [0xef, 0xbb, 0xbf])
            if string.first == "\u{feff}" { string.removeFirst() }
            text = string; savedText = string; editor = edit
        } else if let type = UTType(filenameExtension: url.pathExtension),
                  [UTType.executable, .script, .application, .bundle, .archive, .diskImage].contains(where: { type.conforms(to: $0) }) {
            note = "Wasla does not open this kind of file, because opening it could run it."
        } else if !NSWorkspace.shared.open(url) {
            note = "No app on this Mac can open this file."
        }
    }
    var unsaved: Bool { text != savedText }
    func saveText() {
        guard let edit = editor else { return }
        var data = Data(text.utf8)
        if bom { data = Data([0xef, 0xbb, 0xbf]) + data }
        do { try data.write(to: store.file(edit), options: .atomic) } catch { status[edit.id] = "Could not write on this Mac"; return }
        savedText = text; seen[edit.id] = signature(edit); pending.remove(edit.id)
        Task { await save(edit.id) }
    }
    func save(_ id: String) async {
        guard let edit = await store.current(id) else { return }
        guard await store.changed(edit) else { return }
        guard connected(), peer() == edit.peer else { status[id] = "Not on the phone yet. Your changes are kept on this Mac and sent when \(edit.peer) is back."; return }
        status[id] = "Saving to the phone…"
        do {
            switch try await store.save(id, to: server) {
            case .unchanged: status[id] = "Saved"
            case .saved: status[id] = "Saved to the phone"
            case .conflict(let path): status[id] = "The file had changed on the phone, so both are kept. Yours is “\((path as NSString).lastPathComponent)”."
            }
        } catch let error as DiskError where error.reason == "busy" { pending.insert(id) }
        catch { status[id] = Self.message(error, saving: true) }
        await reload()
        if editor?.id == id { editor = await store.current(id) }
    }
    func close(_ edit: PhoneEdit) {
        Task { await store.close(edit.id); status[edit.id] = nil; seen[edit.id] = nil; pending.remove(edit.id); await reload() }
    }
    func changedOnMac(_ edit: PhoneEdit) async -> Bool { await store.changed(edit) }
    private static func message(_ error: Error, saving: Bool) -> String {
        let reason = (error as? DiskError)?.reason ?? "io"
        let why = ["not_allowed": "allow file access in Wasla on your phone", "disabled": "File browsing is turned off on your phone",
                   "no_space": "there is not enough space", "not_found": "the folder or file is no longer on the phone",
                   "notConnected": "the connection dropped", "timeout": "the phone did not answer. Make sure Wasla there is up to date",
                   "too_large": "the file is larger than 500 MB"][reason] ?? "the file could not be transferred"
        return saving ? "Not saved to the phone: \(why). Your changes are kept on this Mac." : "Could not open: \(why)."
    }
}

/// Plain text exactly as typed: no smart quotes, dashes or corrections.
private struct PlainEditor: NSViewRepresentable {
    @Binding var text: String
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlainEditor
        init(_ parent: PlainEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) { if let view = notification.object as? NSTextView { parent.text = view.string } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let view = scroll.documentView as? NSTextView {
            view.delegate = context.coordinator
            view.isRichText = false; view.allowsUndo = true; view.usesFindBar = true
            view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticTextReplacementEnabled = false; view.isAutomaticSpellingCorrectionEnabled = false
            view.isAutomaticDataDetectionEnabled = false; view.isAutomaticLinkDetectionEnabled = false
            view.smartInsertDeleteEnabled = false
            view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            view.textContainerInset = NSSize(width: 8, height: 8)
            view.string = text
        }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }
}

struct EditorSheet: View {
    @Bindable var editing: Editing
    let edit: PhoneEdit
    @State private var confirm = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Look.fileName((edit.path as NSString).lastPathComponent)).font(.headline)
                Text(editing.status[edit.id] ?? edit.path).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            PlainEditor(text: $editing.text).border(Color(nsColor: .separatorColor))
            HStack {
                Spacer()
                Button("Close") { if editing.unsaved { confirm = true } else { editing.editor = nil } }.keyboardShortcut(.cancelAction)
                Button("Save to Phone") { editing.saveText() }.buttonStyle(.borderedProminent).keyboardShortcut("s")
            }
        }
        .padding(16).frame(minWidth: 640, idealWidth: 760, minHeight: 440, idealHeight: 560)
        .confirmationDialog("Close without saving?", isPresented: $confirm) {
            Button("Discard changes", role: .destructive) { editing.editor = nil }
        }
    }
}

/// The open edits, above the file list.
struct EditsBar: View {
    let editing: Editing
    @State private var closing: PhoneEdit?
    var body: some View {
        if !editing.edits.isEmpty || !editing.note.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(editing.edits) { edit in
                    HStack(spacing: 8) {
                        Image(systemName: "pencil").accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(Look.fileName((edit.path as NSString).lastPathComponent)) is open for editing").lineLimit(1).truncationMode(.middle)
                            Text(editing.status[edit.id] ?? edit.path).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Button("Show") { editing.show(edit) }
                        Button("Save Now") { Task { await editing.save(edit.id) } }
                        Button("Done") { Task { if await editing.changedOnMac(edit) { closing = edit } else { editing.close(edit) } } }
                    }
                }
                if !editing.note.isEmpty { Note(text: editing.note) }
            }
            .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .confirmationDialog("This file has changes that are not on the phone.", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } })) {
                Button("Move my copy to the Trash", role: .destructive) { if let edit = closing { editing.close(edit) }; closing = nil }
            }
        }
    }
}

import SwiftUI
import AppKit
import WaslaCore

/// Where the phone's files are being browsed. It outlives the page, so coming back keeps the folder.
@MainActor @Observable final class FileBrowser {
    private(set) var path = ""
    private(set) var entries: [RemoteEntry] = []
    var selection = Set<String>()
    var search = ""
    private(set) var loading = false
    private(set) var message = ""
    private(set) var truncated = false
    private(set) var notice = ""
    @ObservationIgnored private var request = UUID()
    private let model: Model
    init(model: Model) { self.model = model }

    static let shortcuts = [("Download", "Download"), ("Camera", "DCIM/Camera"), ("Screenshots", "DCIM/Screenshots"), ("Documents", "Documents"), ("WhatsApp media", "Android/media/com.whatsapp/WhatsApp/Media"), ("All folders", "")]
    var folders: [String] { path.split(separator: "/").map(String.init) }
    var shown: [RemoteEntry] {
        entries.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }.sorted { a, b in a.isDirectory != b.isDirectory ? a.isDirectory : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
    func join(_ name: String) -> String { path.isEmpty ? name : path + "/" + name }
    func editable(_ names: Set<String>) -> Bool { names.count == 1 && entries.first { $0.name == names.first }?.isDirectory == false }
    func isFolder(_ name: String) -> Bool { entries.first { $0.name == name }?.isDirectory == true }
    func navigate(_ next: String) { path = next; selection.removeAll(); search = ""; notice = ""; refresh() }
    func up() { navigate(folders.dropLast().joined(separator: "/")) }
    func refresh(keep: Bool = false) {
        let token = UUID(); request = token; message = ""
        if !keep { loading = true; entries = []; truncated = false }
        model.server?.listFiles(path: path) { [weak self] result in Task { @MainActor in
            guard let self, self.request == token else { return }
            self.loading = false
            switch result {
            case .success(let listing): self.entries = listing.entries; self.truncated = listing.truncated
            case .failure(let error): self.message = Self.text(error)
            }
        } }
    }
    func download(_ names: Set<String>) {
        notice = "Preparing download…"
        model.server?.download(paths: names.map { join($0) }) { [weak self] result in Task { @MainActor in
            switch result {
            case .success(let count): self?.notice = count == 1 ? "1 file is downloading to Downloads." : "\(count) files are downloading to Downloads."
            case .failure(let error): self?.notice = Self.text(error)
            }
        } }
    }
    func chooseUpload() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        if panel.runModal() == .OK { send(panel.urls, folder: path) }
    }
    func send(_ urls: [URL], folder: String?) {
        let files = urls.filter { !$0.hasDirectoryPath && ((try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true) }
        notice = files.count < urls.count ? "Folders can't be uploaded yet. Choose files." : ""
        guard !files.isEmpty else { return }
        model.send(files, toFolder: folder)
    }
    static func text(_ error: BrowseError) -> String {
        switch error { case .not_allowed: return "Allow file access in Wasla on your phone."
        case .disabled: return "File browsing is turned off on your phone."
        case .timeout: return "No answer from the phone. Make sure Wasla on the phone is up to date."
        case .notConnected: return "Phone is not connected."
        case .not_found: return "This folder or file was not found on your phone."
        case .invalid_path: return "This folder path is not valid."
        case .too_many: return "Too many files were selected. Select fewer files."
        case .io: return "Could not access files on your phone." }
    }
}

private struct FileRow: Identifiable {
    let entry: RemoteEntry
    var id: String { entry.name }
}

struct FilesPage: View {
    let model: Model
    @Bindable var browser: FileBrowser
    private var connected: Bool { model.status?.connected == true }
    private var rows: [FileRow] { browser.shown.map(FileRow.init) }
    private var subtitle: String {
        guard connected, !browser.loading, browser.message.isEmpty, !browser.entries.isEmpty else { return "" }
        let count = browser.entries.count == 1 ? "1 item" : "\(browser.entries.count.formatted()) items"
        return browser.truncated ? count + " · only the first 5,000 are shown" : count
    }
    var body: some View {
        VStack(spacing: 0) {
            if let editing = model.editing { EditsBar(editing: editing) }
            if !browser.notice.isEmpty { Note(text: browser.notice).padding(.horizontal, 20).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            pathBar
        }
        .navigationTitle(browser.folders.last ?? "Phone Files")
        .navigationSubtitle(subtitle)
        .searchable(text: $browser.search, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Enclosing Folder", systemImage: "chevron.backward") { browser.up() }.disabled(browser.path.isEmpty).keyboardShortcut(.upArrow)
            }
            ToolbarItem {
                Menu("Go") { ForEach(FileBrowser.shortcuts, id: \.1) { shortcut in Button(shortcut.0) { browser.navigate(shortcut.1) } } }
                    .help("Go to a folder")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") { browser.refresh() }.help("Refresh")
                Button("Upload to Phone…", systemImage: "square.and.arrow.up") { browser.chooseUpload() }.help("Upload to this folder")
                Button("Edit", systemImage: "pencil") { if let name = browser.selection.first { model.editing?.open(browser.join(name)) } }.help("Edit")
                    .disabled(!connected || !browser.editable(browser.selection) || model.editing?.opening == true)
                Button("Download", systemImage: "square.and.arrow.down") { browser.download(browser.selection) }.help("Download").disabled(browser.selection.isEmpty)
            }
        }
    }
    @ViewBuilder private var content: some View {
        if !connected { ContentUnavailableView("Phone Not Connected", systemImage: "wifi.slash", description: Text("Put your phone on the same Wi-Fi. Wasla reconnects on its own.")) }
        else if browser.loading { ProgressView("Loading files…") }
        else if !browser.message.isEmpty { ContentUnavailableView("Could Not Open This Folder", systemImage: "exclamationmark.triangle", description: Text(browser.message)) }
        else if rows.isEmpty {
            if browser.search.isEmpty { ContentUnavailableView("This Folder Is Empty", systemImage: "folder", description: Text("Drop files here to upload them.")) }
            else { ContentUnavailableView.search(text: browser.search) }
        } else { table }
    }
    private var table: some View {
        Table(rows, selection: $browser.selection) {
            TableColumn("Name") { row in
                HStack(spacing: 6) {
                    Image(nsImage: Look.fileIcon(row.entry.name, folder: row.entry.isDirectory)).resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                    Text(Look.fileName(row.entry.name)).lineLimit(1).truncationMode(.middle).help(row.entry.name)
                }
            }
            TableColumn("Date Modified") { row in Text(row.entry.modified.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary) }.width(min: 90, ideal: 120, max: 160)
            TableColumn("Size") { row in Text(row.entry.isDirectory ? "—" : Look.bytes(row.entry.size)).foregroundStyle(.secondary).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 60, ideal: 80, max: 110)
        }
        // The table's own double-click action keeps single-click selection working.
        .contextMenu(forSelectionType: String.self) { names in
            Button("Download") { browser.download(names) }.disabled(names.isEmpty)
            Button("Edit") { if let name = names.first { model.editing?.open(browser.join(name)) } }.disabled(!browser.editable(names))
        } primaryAction: { names in
            if let name = names.first, names.count == 1, browser.isFolder(name) { browser.navigate(browser.join(name)) }
        }
    }
    /// The way here. A deep path keeps the first folder and the last two.
    private var pathBar: some View {
        let folders = browser.folders
        var steps: [(title: String, path: String?)] = [("Internal storage", "")]
        steps += folders.enumerated().map { ($0.element, folders.prefix($0.offset + 1).joined(separator: "/")) }
        if steps.count > 4 { steps = [steps[0], ("…", nil)] + steps.suffix(2) }
        return HStack(spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                if index > 0 { Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true) }
                if let path = step.path { Button(step.title) { browser.navigate(path) }.buttonStyle(.plain).lineLimit(1) } else { Text(step.title) }
            }
            Spacer(minLength: 0)
        }
        .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 26)
    }
}

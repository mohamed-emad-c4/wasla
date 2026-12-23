import SwiftUI
import AppKit
import WaslaCore

/// Settings in its own window with tabs, opened with ⌘, like any Mac app.
@MainActor func makeSettingsWindow(model: Model) -> NSWindow {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    func add(_ title: String, _ symbol: String, height: CGFloat, _ view: some View) {
        let host = NSHostingController(rootView: view.frame(width: 560, height: height))
        host.title = title
        host.preferredContentSize = NSSize(width: 560, height: height)
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        tabs.addTabViewItem(item)
    }
    add("General", "gearshape", height: 500, GeneralSettings(model: model))
    add("Phone", "iphone", height: 160, PhoneSettings(model: model))
    add("Quick Replies", "text.bubble", height: 340, RepliesSettings(replies: model.replies))
    let window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.toolbarStyle = .preference
    window.isReleasedWhenClosed = false
    window.center()
    return window
}

struct GeneralSettings: View {
    @Bindable var model: Model
    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(get: { model.login }, set: { model.setLogin($0) }))
                if let clipboard = model.clipboard {
                    Toggle(isOn: Binding(get: { clipboard.enabled }, set: { clipboard.setEnabled($0) })) {
                        Text("Share clipboard with phone")
                        Text(clipboard.note.isEmpty ? "Copy on one, paste on the other." : clipboard.note)
                    }
                }
                if let codes = model.codes {
                    Toggle(isOn: Binding(get: { codes.enabled }, set: { codes.setEnabled($0) })) {
                        Text("Copy verification codes")
                        Text("A code that reaches the phone by SMS is ready to paste here.")
                    }
                }
                if let remote = model.remote {
                    Toggle(isOn: Binding(get: { remote.enabled }, set: { remote.setEnabled($0) })) {
                        Text("Let the phone control volume and slides")
                        Text(remote.needsAccessibility ? "To change slides, allow Wasla in System Settings, Privacy & Security, Accessibility." : "Slides need the Accessibility permission.")
                    }
                }
            }
            Section("Files") {
                LabeledContent("Save received files to", value: "Downloads")
                Picker(selection: $model.photoChoice) {
                    Text("Ask every time").tag("ask")
                    ForEach(PhotoSize.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                } label: { Text("Photos sent to the phone"); Text("Originals on the Mac are never changed.") }
            }
            if let error = model.error { Section { Note(text: error, symbol: "exclamationmark.triangle", error: true) } }
        }.formStyle(.grouped)
    }
}

struct PhoneSettings: View {
    let model: Model
    @State private var confirmForget = false
    var body: some View {
        Form {
            Section {
                if let peer = model.status?.peer {
                    Row(peer, "Paired") {
                        Button("Forget This Phone…", role: .destructive) { confirmForget = true }
                            .confirmationDialog("Forget this phone?", isPresented: $confirmForget) { Button("Forget phone", role: .destructive) { model.server?.forget() } }
                    }
                } else {
                    Row("No phone paired", "Open the Wasla window to see the pairing code.") { Button("Open Wasla") { model.openWindow?(.overview) } }
                }
            }
        }.formStyle(.grouped)
    }
}

import SwiftUI
import AppKit
import WaslaCore

enum Section: String, CaseIterable, Identifiable {
    case home = "Home", files = "Phone files", photos = "Photos", messages = "Messages", apps = "Phone apps", camera = "Camera", transfers = "Transfers", notifications = "Notifications", settings = "Settings"
    var id: String { rawValue }
}

struct MainWindow: View {
    @Bindable var model: Model
    @State private var path = ""
    @State private var entries: [RemoteEntry] = []
    @State private var selection = Set<String>()
    @State private var search = ""
    @State private var loading = false
    @State private var message = ""
    @State private var truncated = false
    @State private var request = UUID()
    @State private var confirmForget = false
    @State private var notice = ""
    let shortcuts = [("Download", "Download"), ("Camera", "DCIM/Camera"), ("Screenshots", "DCIM/Screenshots"), ("Documents", "Documents"), ("WhatsApp media", "Android/media/com.whatsapp/WhatsApp/Media"), ("All folders", "")]
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                Text("Wasla").font(.title2.bold()).padding(.bottom)
                ForEach(Section.allCases) { section in Button(section.rawValue) { model.section = section }.buttonStyle(.plain).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(model.section == section ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6)) }
                Spacer()
                if let error = model.error ?? model.status?.error { Text(error).font(.caption).foregroundStyle(.red) }
                Text(model.status?.peer ?? "No phone paired").bold()
                Text(model.status?.connected == true ? "Connected" : "Not connected").foregroundStyle(.secondary)
            }.padding().frame(width: 190).background(.quaternary)
            Group {
                if model.status?.peer == nil { pairing }
                else { content }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(20)
        }.frame(minWidth: 750, minHeight: 500)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            let folder: String? = model.section == .files ? path : nil
            for provider in providers { _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in send([url], folder: folder) } } } }
            return !providers.isEmpty
        }
        .onChange(of: model.status?.connected) { _, connected in if connected == true && model.section == .files { refresh() }; if connected == true && model.section == .photos { model.gallery?.refresh() } }
        .onChange(of: model.section) { _, section in if section == .files { refresh() } }
        // An upload that finishes while its folder is open should show up.
        .onChange(of: model.transfers.filter { $0.direction == .outgoing && $0.state == .done }.count) { old, new in
            if new > old && model.section == .files { refresh(keep: true) }
        }
    }
    var pairing: some View { PairingView(model: model).frame(maxWidth: .infinity, maxHeight: .infinity) }
    @ViewBuilder var content: some View {
        switch model.section {
        case .home:
            ScrollView { VStack(alignment: .leading, spacing: 20) {
                Text("Home").font(.title.bold())
                GroupBox("Connection") { Text(model.status?.connected == true ? "Connected to \(model.status?.peer ?? "phone")" : "Waiting for phone").frame(maxWidth: .infinity, alignment: .leading) }
                if let screen = model.screen { ScreenCard(mirror: screen, connected: model.status?.connected == true) }
                if let calls = model.calls { CallCard(calls: calls) }
                if let disk = model.disk { DiskCard(disk: disk, connected: model.status?.connected == true) }
                PhoneFeaturesView(model: model)
                if let links = model.links { GroupBox("Send a link") { VStack(alignment: .leading) { Text("Sends the page open in your browser, or a copied link."); Button("Send to phone") { links.send() }.disabled(model.status?.connected != true); if !links.message.isEmpty { Text(links.message) } }.frame(maxWidth: .infinity, alignment: .leading) } }
                if let media = model.media { MediaCard(media: media, connected: model.status?.connected == true) }
                GroupBox("Send to phone") { VStack(alignment: .leading) { Text("Drop files here to send to Downloads on your phone."); Button("Choose files…") { model.chooseFiles() } }.frame(maxWidth: .infinity, alignment: .leading) }
                Text("Recent transfers").font(.headline)
                ForEach(Array(model.transfers.suffix(5))) { TransferRow(transfer: $0, model: model) }
                Text("Recent notifications").font(.headline)
                ForEach(Array(model.phoneNotifications.prefix(5))) { item in HStack { AppIcon(data: item.icon); Text("\(item.app): \(item.title)") } }
            } }
        case .files: files.onAppear { refresh() }
        case .photos:
            if let gallery = model.gallery { GalleryView(gallery: gallery, connected: model.status?.connected == true) }
        case .messages:
            if let texts = model.texts { MessagesView(messages: texts, connected: model.status?.connected == true) }
        case .apps:
            if let screen = model.screen { AppsView(mirror: screen, connected: model.status?.connected == true) }
        case .camera:
            if let screen = model.screen { CameraView(mirror: screen, connected: model.status?.connected == true) }
        case .transfers:
            VStack(alignment: .leading) { HStack { Text("Transfers").font(.title.bold()); Spacer(); Button("Clear finished") { model.server?.clearFinishedTransfers() } }; ScrollView { LazyVStack(alignment: .leading, spacing: 16) { ForEach(model.transfers) { TransferRow(transfer: $0, model: model); Divider() } } } }
        case .notifications:
            VStack(alignment: .leading) { Text("Notifications").font(.title.bold()); ScrollView { LazyVStack(alignment: .leading) { ForEach(model.phoneNotifications) { NotificationRow(notification: $0, model: model); Divider() } } } }
        case .settings:
            VStack(alignment: .leading, spacing: 20) { Text("Settings").font(.title.bold()); Toggle("Launch at login", isOn: Binding(get: { model.login }, set: { model.setLogin($0) })); Text("Save received files to: Downloads"); if let remote = model.remote { Toggle("Let the phone control volume and slides", isOn: Binding(get: { remote.enabled }, set: { remote.setEnabled($0) })); if remote.needsAccessibility { Text("To change slides, allow Wasla in System Settings, Privacy & Security, Accessibility.").font(.caption) } }; if let clipboard = model.clipboard { Toggle("Share clipboard with phone", isOn: Binding(get: { clipboard.enabled }, set: { clipboard.setEnabled($0) })); if !clipboard.note.isEmpty { Text(clipboard.note).font(.caption) } }; Button("Forget this phone") { confirmForget = true }.confirmationDialog("Forget this phone?", isPresented: $confirmForget) { Button("Forget phone", role: .destructive) { model.server?.forget() } } }
        }
    }
    var files: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Phone files").font(.title.bold()); Spacer(); Button("Refresh") { refresh() }; Button("Upload to phone…") { chooseUpload() }; Button("Download") { download(selection) }.disabled(selection.isEmpty) }
            // Wraps onto more rows instead of cutting the names in a narrow window.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading) {
                ForEach(shortcuts, id: \.1) { shortcut in Button(shortcut.0) { navigate(shortcut.1) }.fixedSize() }
            }
            HStack { Button("Internal storage") { navigate("") }; ForEach(Array(path.split(separator: "/").enumerated()), id: \.offset) { index, component in Text("›"); Button(String(component)) { navigate(path.split(separator: "/").prefix(index + 1).joined(separator: "/")) } } }
            TextField("Search this folder", text: $search).textFieldStyle(.roundedBorder)
            if model.status?.connected != true { Text("Phone is not connected.").foregroundStyle(.secondary) }
            else if loading { ProgressView("Loading files…") }
            else if !message.isEmpty { Text(message) }
            if !notice.isEmpty { Text(notice).foregroundStyle(.secondary) }
            if truncated { Text("Only the first 5,000 items are shown.").foregroundStyle(.secondary) }
            let shown = entries.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }.sorted { a, b in a.isDirectory != b.isDirectory ? a.isDirectory : a.name.localizedStandardCompare(b.name) == .orderedAscending }
            if !loading && message.isEmpty && shown.isEmpty && model.status?.connected == true { Text("This folder is empty.").foregroundStyle(.secondary) }
            List(selection: $selection) {
                HStack { Text("Name").frame(maxWidth: .infinity, alignment: .leading); Text("Modified").frame(width: 150); Text("Size").frame(width: 90) }.font(.caption.bold())
                ForEach(shown, id: \.name) { entry in
                    HStack { Label(entry.name, systemImage: entry.isDirectory ? "folder" : "doc").frame(maxWidth: .infinity, alignment: .leading); Text(entry.modified, style: .date).frame(width: 150); Text(entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)).frame(width: 90) }.tag(entry.name)
                }
            }
            // The list's own double-click action keeps single-click selection working.
            .contextMenu(forSelectionType: String.self) { names in
                Button("Download") { download(names) }.disabled(names.isEmpty)
            } primaryAction: { names in
                if let name = names.first, names.count == 1, entries.first(where: { $0.name == name })?.isDirectory == true { navigate(join(name)) }
            }
        }
    }
    func join(_ name: String) -> String { path.isEmpty ? name : path + "/" + name }
    func navigate(_ next: String) { path = next; selection.removeAll(); search = ""; notice = ""; refresh() }
    func refresh(keep: Bool = false) {
        let token = UUID(); request = token; message = ""
        if !keep { loading = true; entries = []; truncated = false }
        model.server?.listFiles(path: path) { result in Task { @MainActor in
            guard request == token else { return }; loading = false
            switch result { case .success(let listing): entries = listing.entries; truncated = listing.truncated
            case .failure(let error): message = errorText(error) }
        } }
    }
    func download(_ names: Set<String>) {
        notice = "Preparing download…"
        model.server?.download(paths: names.map { join($0) }) { result in Task { @MainActor in
            switch result {
            case .success(let count): notice = count == 1 ? "1 file is downloading to Downloads." : "\(count) files are downloading to Downloads."
            case .failure(let error): notice = errorText(error)
            }
        } }
    }
    func chooseUpload() { let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false; if panel.runModal() == .OK { send(panel.urls, folder: path) } }
    func send(_ urls: [URL], folder: String?) {
        let files = urls.filter { !$0.hasDirectoryPath && ((try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true) }
        notice = files.count < urls.count ? "Folders can't be uploaded yet. Choose files." : ""
        guard !files.isEmpty else { return }
        if let folder { model.server?.send(urls: files, toFolder: folder) } else { model.send(files) }
    }
    func errorText(_ error: BrowseError) -> String {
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
struct NotificationRow: View {
    let notification: PhoneNotification
    let model: Model
    @State private var reply = ""
    var body: some View { VStack(alignment: .leading) { HStack { AppIcon(data: notification.icon); Text(notification.app).bold(); Spacer(); Button("Dismiss") { model.server?.dismissNotification(notification.key) } }; Text(notification.title).bold(); Text(notification.text); if notification.canReply { HStack { TextField("Reply", text: $reply); Button("Send") { model.server?.replyNotification(notification.key, text: reply); reply = "" }.disabled(reply.isEmpty) } } }.padding(.vertical, 8) }
}
/// The sending app's logo, as the phone sent it.
struct AppIcon: View {
    let data: Data?
    var body: some View {
        if let data, let image = NSImage(data: data) { Image(nsImage: image).resizable().frame(width: 20, height: 20) }
        else { Image(systemName: "app.badge").frame(width: 20, height: 20).foregroundStyle(.secondary) }
    }
}
struct PairingView: View {
    let model: Model
    var body: some View {
        VStack(spacing: 12) {
            if let uri = model.status?.uri, let qr = model.qr(uri) {
                // Whole multiples of the module size keep the code sharp.
                Image(nsImage: qr).interpolation(.none).resizable().frame(width: qr.size.width * floor(256 / qr.size.width), height: qr.size.height * floor(256 / qr.size.height)).padding(12).background(.white).frame(width: 280, height: 280)
            } else { ProgressView("Preparing pairing code…") }
            Text("Open Wasla on your phone and scan this code. Keep both devices on the same Wi-Fi.").fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
        }
    }
}

import SwiftUI
import AppKit
import WaslaCore

enum Section: String, CaseIterable, Identifiable {
    case home = "Home", files = "Phone files", photos = "Photos", messages = "Messages", calls = "Calls", contacts = "Contacts", apps = "Phone apps", camera = "Camera", microphone = "Microphone", transfers = "Transfers", notifications = "Notifications", settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .home: "house"
        case .files: "folder"
        case .photos: "photo"
        case .messages: "message"
        case .calls: "phone"
        case .contacts: "person.crop.circle"
        case .apps: "square.grid.2x2"
        case .camera: "camera"
        case .microphone: "mic"
        case .transfers: "arrow.left.arrow.right"
        case .notifications: "bell"
        case .settings: "gearshape"
        }
    }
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
    @State private var showHistory = false
    @State private var confirmClearHistory = false
    let shortcuts = [("Download", "Download"), ("Camera", "DCIM/Camera"), ("Screenshots", "DCIM/Screenshots"), ("Documents", "Documents"), ("WhatsApp media", "Android/media/com.whatsapp/WhatsApp/Media"), ("All folders", "")]
    private var connected: Bool { model.status?.connected == true }
    var body: some View {
        HStack(spacing: 12) {
            sidebar
            Group {
                if model.status?.peer == nil { PairingPage(model: model) }
                else { content }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.top, 20).padding(.horizontal, 6)
        }
        .padding(12)
        .foregroundStyle(Theme.ink)
        .background(Backdrop())
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 560)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            let folder: String? = model.section == .files ? path : nil
            for provider in providers { _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in send([url], folder: folder) } } } }
            return !providers.isEmpty
        }
        .onChange(of: model.status?.connected) { _, connected in if connected == true && model.section == .files { refresh() }; if connected == true && model.section == .photos { model.gallery?.refresh() } }
        .onChange(of: model.section) { _, section in if section == .files { refresh() } }
        .sheet(item: Binding(get: { model.editing?.editor }, set: { model.editing?.editor = $0 })) { edit in
            if let editing = model.editing { EditorSheet(editing: editing, edit: edit) }
        }
        // An upload that finishes while its folder is open should show up.
        .onChange(of: model.transfers.filter { $0.direction == .outgoing && $0.state == .done }.count) { old, new in
            if new > old && model.section == .files { refresh(keep: true) }
        }
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Room for the window's own buttons.
            Color.clear.frame(height: 30)
            ForEach(Section.allCases) { section in SidebarItem(section: section, selected: model.section == section) { model.section = section } }
            Spacer(minLength: 8)
            if let error = model.error ?? model.status?.error { Note(text: error, symbol: "exclamationmark.triangle", color: Theme.danger).padding(.horizontal, 4) }
            HStack(spacing: 10) {
                IconTile(symbol: "iphone", size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.status?.peer ?? "No phone paired").font(.system(size: 12.5, weight: .bold)).lineLimit(1)
                    Text(connected ? "Connected" : "Not connected").font(.system(size: 11.5)).foregroundStyle(connected ? Theme.ok : Theme.mute)
                }
            }.card(padding: 10, radius: 14).accessibilityElement(children: .combine)
        }
        .padding(12).frame(width: 214).frame(maxHeight: .infinity)
        .glassPanel(radius: 18)
    }
    @ViewBuilder var content: some View {
        switch model.section {
        case .home: home
        case .files: files.onAppear { refresh() }
        case .photos:
            if let gallery = model.gallery { GalleryView(gallery: gallery, connected: connected) }
        case .messages:
            if let texts = model.texts { MessagesView(messages: texts, replies: model.replies, connected: connected) }
        case .calls:
            if let book = model.phoneBook { CallsView(book: book, connected: connected) { model.message($0) } }
        case .contacts:
            if let book = model.phoneBook { ContactsView(book: book, connected: connected) { model.message($0) } }
        case .apps:
            if let screen = model.screen { AppsView(mirror: screen, connected: connected) }
        case .camera:
            if let screen = model.screen { CameraView(mirror: screen, connected: connected) }
        case .microphone:
            if let screen = model.screen { MicrophoneView(mirror: screen, connected: connected) }
        case .transfers: transfersPage
        case .notifications: notificationsPage
        case .settings: settings
        }
    }

    // MARK: Home
    var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                hero
                if let screen = model.screen { ScreenCard(mirror: screen) }
                if let calls = model.calls { CallCard(calls: calls) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 4), spacing: 14) {
                    ActionTile(title: "Phone files", subtitle: "Browse and download", symbol: "folder.fill", from: 0x0a6fd0, to: 0x3aa8ff) { model.section = .files }
                    if let links = model.links { ActionTile(title: "Send a link", subtitle: "Browser page or copied link", symbol: "link", from: 0x00695f, to: 0x0b9a8a) { links.send() }.disabled(!connected) }
                    if let disk = model.disk { ActionTile(title: "Open in Finder", subtitle: "Phone storage as a disk", symbol: "externaldrive.fill", from: 0x4a4fc4, to: 0x7c7ff0) { disk.open() }.disabled(!connected || disk.busy) }
                    ActionTile(title: "Phone camera", subtitle: "Back or front", symbol: "camera.fill", from: 0xa2477a, to: 0xd9699f) { model.section = .camera }
                }
                if let links = model.links, !links.message.isEmpty { Note(text: links.message) }
                if let disk = model.disk { DiskStatus(disk: disk) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14, alignment: .top)], spacing: 14) {
                    if let media = model.media { MediaCard(media: media, connected: connected) }
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle("Recent notifications")
                        if model.phoneNotifications.isEmpty { Text("No notifications.").font(.system(size: 12.5)).foregroundStyle(Theme.mute) }
                        ForEach(Array(model.phoneNotifications.prefix(5))) { item in
                            HStack(spacing: 10) {
                                AppIcon(data: item.icon, name: item.app, size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(item.app) · \(item.title)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    if !item.text.isEmpty { Text(item.text).font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1) }
                                }
                            }
                        }
                    }.card()
                }
                VStack(alignment: .leading, spacing: 12) {
                    CardTitle("Recent transfers")
                    if model.transfers.isEmpty { Text("No transfers yet.").font(.system(size: 12.5)).foregroundStyle(Theme.mute) }
                    ForEach(Array(model.transfers.suffix(5))) { TransferRow(transfer: $0, model: model) }
                }.card()
                DropZone(text: "Drop files here to send to Downloads on your phone.")
            }.padding(2).padding(.bottom, 8)
        }
    }
    var hero: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle().fill(connected ? Theme.ok : Theme.mute).frame(width: 8, height: 8)
                    Text(connected ? "Connected on the same Wi-Fi" : "Waiting for phone").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(connected ? Theme.ok : Theme.mute)
                }
                Text(model.status?.peer ?? "Phone").font(.system(size: 28, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                BatteryLabel(model: model)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { heroButtons }
                    VStack(alignment: .leading, spacing: 8) { heroButtons }
                }
                Text("In the phone screen window: click and drag to touch, right-click or Escape for Back, ⌘V to paste.")
                    .font(.system(size: 11)).foregroundStyle(Theme.mute).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360, alignment: .leading)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                LinkIllustration(connected: connected).frame(width: 260, height: 123)
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 20)
        .surface(LinearGradient(colors: [Theme.heroStart, Theme.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing), RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    @ViewBuilder var heroButtons: some View {
        if let screen = model.screen { Button("Show phone screen", systemImage: "rectangle.on.rectangle") { screen.show(.screen, title: "Phone screen") }.buttonStyle(.primaryPill).disabled(!connected || screen.busy) }
        Button("Send files", systemImage: "square.and.arrow.up") { model.chooseFiles() }.buttonStyle(.pill)
        Button(model.ringTitle, systemImage: "bell.and.waves.left.and.right") { model.toggleRing() }.buttonStyle(.pill).disabled(!connected)
    }

    // MARK: Transfers and notifications
    var transfersPage: some View {
        let running = model.transfers.filter { $0.state == .active || $0.state == .queued }.count
        return VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: "arrow.left.arrow.right", title: "Transfers", subtitle: running == 0 ? "Nothing in progress" : "\(running) in progress") {
                Picker("Show", selection: $showHistory) { Text("Now").tag(false); Text("History").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if showHistory { Button("Clear history", systemImage: "trash") { confirmClearHistory = true }.buttonStyle(.pill).disabled(model.history.isEmpty)
                    .confirmationDialog("Clear the transfer history? Files are not deleted.", isPresented: $confirmClearHistory) { Button("Clear history", role: .destructive) { model.server?.clearHistory() } } }
                else { Button("Clear finished", systemImage: "checkmark") { model.server?.clearFinishedTransfers() }.buttonStyle(.pill) }
            }
            if showHistory {
                if model.history.isEmpty { EmptyState(symbol: "clock", text: "Nothing sent or received yet.") }
                else { ScrollView { LazyVStack(spacing: 8) { ForEach(model.history) { HistoryRow(record: $0).card(padding: 10, radius: 14) } }.padding(2) } }
            }
            else if model.transfers.isEmpty { EmptyState(symbol: "tray", text: "No transfers yet.") }
            else { ScrollView { LazyVStack(spacing: 12) { ForEach(model.transfers) { TransferRow(transfer: $0, model: model).card(padding: 14) } }.padding(2) } }
        }
    }
    var notificationsPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: "bell", title: "Notifications", subtitle: "Dismissing here also dismisses on the phone")
            if model.phoneNotifications.isEmpty { EmptyState(symbol: "bell.slash", text: "No notifications.") }
            else { ScrollView { LazyVStack(spacing: 12) { ForEach(model.phoneNotifications) { NotificationRow(notification: $0, model: model).card(padding: 14) } }.padding(2) } }
        }
    }

    // MARK: Settings
    var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(symbol: "gearshape", title: "Settings", subtitle: "Wasla on this Mac")
                VStack(alignment: .leading, spacing: 18) {
                    SettingToggle(title: "Launch at login", subtitle: "Start Wasla when you sign in", isOn: Binding(get: { model.login }, set: { model.setLogin($0) }))
                    if let clipboard = model.clipboard {
                        SettingToggle(title: "Share clipboard with phone", subtitle: "Copy on one, paste on the other", isOn: Binding(get: { clipboard.enabled }, set: { clipboard.setEnabled($0) }))
                        if !clipboard.note.isEmpty { Note(text: clipboard.note, symbol: "doc.on.clipboard") }
                    }
                    if let remote = model.remote {
                        SettingToggle(title: "Let the phone control volume and slides", subtitle: "Slides need the Accessibility permission", isOn: Binding(get: { remote.enabled }, set: { remote.setEnabled($0) }))
                        if remote.needsAccessibility { Note(text: "To change slides, allow Wasla in System Settings, Privacy & Security, Accessibility.", symbol: "exclamationmark.triangle") }
                    }
                    SettingText(title: "Save received files to", subtitle: "Downloads")
                    HStack {
                        SettingText(title: "Photos sent to the phone", subtitle: "Originals on the Mac are never changed")
                        Picker("Photos sent to the phone", selection: $model.photoChoice) {
                            Text("Ask every time").tag("ask")
                            ForEach(PhotoSize.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                        }.labelsHidden().fixedSize()
                    }
                }.card(padding: 18)
                RepliesSettings(replies: model.replies)
                HStack(spacing: 12) {
                    IconTile(symbol: "iphone")
                    SettingText(title: model.status?.peer ?? "Phone", subtitle: "Paired")
                    Button("Forget this phone", role: .destructive) { confirmForget = true }.buttonStyle(.pill)
                        .confirmationDialog("Forget this phone?", isPresented: $confirmForget) { Button("Forget phone", role: .destructive) { model.server?.forget() } }
                }.card(padding: 18)
            }.padding(2)
        }
    }

    // MARK: Phone files
    var files: some View {
        let shown = entries.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }.sorted { a, b in a.isDirectory != b.isDirectory ? a.isDirectory : a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 12) {
            PageHeader(symbol: "folder", title: "Phone files", subtitle: (["Internal storage"] + path.split(separator: "/").map(String.init)).joined(separator: " › ")) {
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.pill).help("Refresh").accessibilityLabel("Refresh")
                Button("Upload to phone…", systemImage: "square.and.arrow.up") { chooseUpload() }.buttonStyle(.pill)
                Button("Edit", systemImage: "pencil") { if let name = selection.first { model.editing?.open(join(name)) } }.buttonStyle(.pill)
                    .disabled(!connected || !editable(selection) || model.editing?.opening == true)
                Button("Download", systemImage: "square.and.arrow.down") { download(selection) }.buttonStyle(.primaryPill).disabled(selection.isEmpty)
            }
            // Wraps onto more rows instead of cutting the names in a narrow window.
            FlowRow(spacing: 8) {
                ForEach(shortcuts, id: \.1) { shortcut in
                    Button(shortcut.0) { navigate(shortcut.1) }.buttonStyle(.pill).fixedSize()
                        .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: path == shortcut.1 ? 1.5 : 0))
                        .accessibilityAddTraits(path == shortcut.1 ? .isSelected : [])
                }
            }
            HStack(spacing: 4) {
                Button("Internal storage") { navigate("") }
                ForEach(Array(path.split(separator: "/").enumerated()), id: \.offset) { index, component in
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.mute)
                    Button(String(component)) { navigate(path.split(separator: "/").prefix(index + 1).joined(separator: "/")) }
                }
            }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent).lineLimit(1)
            SearchField(prompt: "Search this folder", text: $search)
            if let editing = model.editing {
                EditsCard(editing: editing)
                if !editing.note.isEmpty { Note(text: editing.note) }
            }
            if !connected { Note(text: "Phone is not connected.", symbol: "wifi.slash") }
            else if loading { ProgressView("Loading files…") }
            else if !message.isEmpty { Note(text: message, symbol: "exclamationmark.triangle") }
            if !notice.isEmpty { Note(text: notice) }
            if truncated { Note(text: "Only the first 5,000 items are shown.") }
            if !loading && message.isEmpty && shown.isEmpty && connected { Note(text: "This folder is empty.", symbol: "folder") }
            VStack(spacing: 4) {
                HStack { Text("NAME").frame(maxWidth: .infinity, alignment: .leading); Text("MODIFIED").frame(width: 120, alignment: .leading); Text("SIZE").frame(width: 80, alignment: .trailing) }
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.mute).padding(.horizontal, 16).padding(.top, 6)
                List(selection: $selection) {
                    ForEach(shown, id: \.name) { entry in
                        HStack {
                            HStack(spacing: 10) {
                                Image(systemName: entry.isDirectory ? "folder.fill" : Self.symbol(entry.name)).foregroundStyle(entry.isDirectory ? Theme.hex(0x0a7fd9) : Theme.mute).frame(width: 20)
                                Text(entry.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(entry.modified, style: .date).frame(width: 120, alignment: .leading).font(.system(size: 12)).foregroundStyle(Theme.mute)
                            Text(entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)).frame(width: 80, alignment: .trailing).font(.system(size: 12)).foregroundStyle(Theme.mute)
                        }.frame(height: 26).listRowSeparator(.hidden).tag(entry.name)
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
                // The list's own double-click action keeps single-click selection working.
                .contextMenu(forSelectionType: String.self) { names in
                    Button("Download") { download(names) }.disabled(names.isEmpty)
                    Button("Edit") { if let name = names.first { model.editing?.open(join(name)) } }.disabled(!editable(names))
                } primaryAction: { names in
                    if let name = names.first, names.count == 1, entries.first(where: { $0.name == name })?.isDirectory == true { navigate(join(name)) }
                }
            }.card(padding: 4)
            DropZone(text: "Drop files here to upload them to this folder")
        }
    }
    private static func symbol(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "gif", "webp": "photo"
        case "mp4", "mov", "mkv", "3gp": "film"
        case "mp3", "m4a", "opus", "ogg", "wav": "music.note"
        case "zip", "rar", "7z": "doc.zipper"
        default: "doc"
        }
    }
    private func editable(_ names: Set<String>) -> Bool { names.count == 1 && entries.first { $0.name == names.first }?.isDirectory == false }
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
        model.send(files, toFolder: folder)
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
struct HistoryRow: View {
    let record: TransferRecord
    private var detail: String {
        let result = record.outcome == "done" ? (record.direction == .incoming ? "Received" : "Sent")
            : record.outcome == "cancelled" ? "Cancelled" : "Failed"
        return [result, ByteCountFormatter.string(fromByteCount: record.size, countStyle: .file), record.date.formatted(date: .abbreviated, time: .shortened)].joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 10) {
            IconTile(symbol: record.direction == .incoming ? "arrow.down" : "arrow.up", size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.system(size: 12)).foregroundStyle(record.outcome == "failed" ? Theme.danger : Theme.mute)
            }
            Spacer(minLength: 0)
            if record.direction == .incoming, let path = record.path, FileManager.default.fileExists(atPath: path) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.buttonStyle(.pill)
            }
        }
    }
}
struct NotificationRow: View {
    let notification: PhoneNotification
    let model: Model
    @State private var reply = ""
    private var source: String {
        guard notification.time > 0 else { return notification.app }
        return notification.app + " · " + Date(timeIntervalSince1970: Double(notification.time) / 1000).formatted(.relative(presentation: .named))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AppIcon(data: notification.icon, name: notification.app, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.mute)
                    Text(notification.title).font(.system(size: 14, weight: .semibold))
                    Text(notification.text).font(.system(size: 13)).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { model.server?.dismissNotification(notification.key) } label: { Image(systemName: "xmark") }.buttonStyle(.pill).help("Dismiss").accessibilityLabel("Dismiss")
            }
            if notification.canReply {
                HStack(spacing: 10) {
                    ReplyMenu(replies: model.replies) { reply = $0 }
                    TextField("Reply", text: $reply).textFieldStyle(.plain).padding(.horizontal, 14).frame(height: 32).background(Theme.chip, in: Capsule())
                    Button("Send", systemImage: "paperplane.fill") { model.server?.replyNotification(notification.key, text: reply); reply = "" }.buttonStyle(.primaryPill).disabled(reply.isEmpty)
                }
            }
        }
    }
}
/// The sending app's logo, as the phone sent it.
struct AppIcon: View {
    let data: Data?
    var name = ""
    var size: CGFloat = 20
    var body: some View {
        if let data, let image = NSImage(data: data) { Image(nsImage: image).resizable().frame(width: size, height: size).accessibilityHidden(true) }
        else { IconTile(symbol: "bell.fill", fill: AnyShapeStyle(Theme.tint(name)), size: size) }
    }
}
struct PairingView: View {
    let model: Model
    var body: some View {
        VStack(spacing: 12) {
            QRCode(model: model)
            Text("Open Wasla on your phone and scan this code. Keep both devices on the same Wi-Fi.").font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity)
    }
}
struct QRCode: View {
    let model: Model
    var body: some View {
        if let uri = model.status?.uri, let qr = model.qr(uri) {
            // Whole multiples of the module size keep the code sharp. White in both appearances.
            Image(nsImage: qr).interpolation(.none).resizable().frame(width: qr.size.width * floor(248 / qr.size.width), height: qr.size.height * floor(248 / qr.size.height))
                .frame(width: 272, height: 272).background(.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityLabel("Pairing QR code")
        } else { ProgressView("Preparing pairing code…").frame(width: 272, height: 272) }
    }
}
/// The window before any phone is paired.
struct PairingPage: View {
    let model: Model
    var body: some View {
        ScrollView {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 44) { steps; code }
                VStack(spacing: 24) { steps; code }
            }.frame(maxWidth: .infinity).padding(.vertical, 40)
        }.defaultScrollAnchor(.center)
    }
    private var steps: some View {
        VStack(alignment: .leading, spacing: 16) {
            LinkIllustration(connected: false).frame(width: 340, height: 160)
            Text("Connect your phone").font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
            step("iphone", "Open Wasla on your phone")
            step("qrcode", "Tap Scan QR and point at this code")
            step("lock.fill", "Stay on the same Wi-Fi. Everything is encrypted.")
        }.frame(width: 340)
    }
    private var code: some View { QRCode(model: model).card(padding: 14, radius: 28).fixedSize() }
    private func step(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) { IconTile(symbol: symbol, size: 30); Text(text).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true) }
    }
}

// MARK: Small pieces
private struct SidebarItem: View {
    let section: Section
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol).frame(width: 20)
                Text(section.rawValue)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: selected ? .bold : .medium))
            .foregroundStyle(selected ? Color.white : Theme.ink)
            .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
            .background {
                let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
                if selected { shape.fill(Theme.brandFill) } else if hovering { shape.fill(Theme.selected) }
            }
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
private struct ActionTile: View {
    let title, subtitle, symbol: String
    let from, to: Int
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                IconTile(symbol: symbol, fill: AnyShapeStyle(Theme.gradient(from, to)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13.5, weight: .semibold))
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.mute).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                }
            }.card(padding: 14).opacity(enabled ? 1 : 0.5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
struct SettingText: View {
    let title, subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.mute)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct SettingToggle: View {
    let title, subtitle: String
    @Binding var isOn: Bool
    var body: some View {
        HStack {
            SettingText(title: title, subtitle: subtitle).accessibilityHidden(true)
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().accessibilityHint(subtitle)
        }
    }
}
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.mute).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain)
        }
        .padding(.horizontal, 14).frame(height: 34)
        .background(Theme.chip, in: Capsule()).overlay(Capsule().strokeBorder(Theme.edge))
    }
}
struct EmptyState: View {
    let symbol, text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40, weight: .light)).accessibilityHidden(true)
            Text(text)
        }.foregroundStyle(Theme.mute).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

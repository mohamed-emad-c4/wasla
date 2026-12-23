import SwiftUI
import AppKit
import WaslaCore

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", notifications = "Notifications"
    case files = "Phone Files", photos = "Photos", transfers = "Transfers"
    case messages = "Messages", calls = "Calls", contacts = "Contacts"
    case apps = "Apps", camera = "Camera", microphone = "Microphone"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "house"
        case .notifications: "bell"
        case .files: "folder"
        case .photos: "photo"
        case .transfers: "arrow.left.arrow.right"
        case .messages: "message"
        case .calls: "phone"
        case .contacts: "person.crop.circle"
        case .apps: "square.grid.2x2"
        case .camera: "camera"
        case .microphone: "mic"
        }
    }
    static let groups: [(title: String, pages: [Page])] = [("", [.overview, .notifications]), ("Files", [.files, .photos, .transfers]),
                                                         ("Communication", [.messages, .calls, .contacts]), ("Use the Phone", [.apps, .camera, .microphone])]
}

struct MainWindow: View {
    @Bindable var model: Model
    @State private var browser: FileBrowser
    init(model: Model) { self.model = model; _browser = State(initialValue: FileBrowser(model: model)) }
    private var connected: Bool { model.status?.connected == true }
    var body: some View {
        Group {
            if model.status?.peer == nil { PairingPage(model: model) }
            else {
                NavigationSplitView {
                    sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 224, max: 280)
                } detail: {
                    detail.navigationTitle(model.page.rawValue).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            let folder: String? = model.page == .files ? browser.path : nil
            for provider in providers { _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in browser.send([url], folder: folder) } } } }
            return !providers.isEmpty
        }
        .onChange(of: model.status?.connected) { _, connected in if connected == true && model.page == .files { browser.refresh() }; if connected == true && model.page == .photos { model.gallery?.refresh() } }
        .onChange(of: model.page) { _, page in if page == .files { browser.refresh() } }
        .sheet(item: Binding(get: { model.editing?.editor }, set: { model.editing?.editor = $0 })) { edit in
            if let editing = model.editing { EditorSheet(editing: editing, edit: edit) }
        }
        // An upload that finishes while its folder is open should show up.
        .onChange(of: model.transfers.filter { $0.direction == .outgoing && $0.state == .done }.count) { old, new in
            if new > old && model.page == .files { browser.refresh(keep: true) }
        }
    }

    private func badge(_ page: Page) -> Text? {
        let count: Int = switch page {
        case .notifications: model.phoneNotifications.count
        case .messages: model.texts?.threads.reduce(0) { $0 + $1.unread } ?? 0
        case .transfers: model.running.count
        default: 0
        }
        return count > 0 ? Text(Look.capped(count)) : nil
    }
    var sidebar: some View {
        List(selection: Binding(get: { model.page }, set: { if let page = $0 { model.page = page } })) {
            ForEach(Page.groups, id: \.title) { group in
                Section {
                    ForEach(group.pages) { page in Label(page.rawValue, systemImage: page.symbol).badge(badge(page)).tag(page) }
                } header: { if !group.title.isEmpty { Text(group.title) } }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let error = model.error ?? model.status?.error { Note(text: error, symbol: "exclamationmark.triangle", error: true) }
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    BidiText(model.status?.peer ?? "Phone").font(.headline).lineLimit(2)
                    HStack(spacing: 5) {
                        Circle().fill(connected ? Color.green : Color.secondary).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text(model.phoneState(short: true)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }.accessibilityElement(children: .combine)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder var detail: some View {
        switch model.page {
        case .overview: OverviewPage(model: model)
        case .notifications: NotificationsPage(model: model)
        case .files: FilesPage(model: model, browser: browser).onAppear { browser.refresh() }
        case .photos:
            if let gallery = model.gallery { GalleryView(gallery: gallery, connected: connected) }
        case .transfers: TransfersPage(model: model)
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
        }
    }
}

extension Model {
    var running: [Transfer] { transfers.filter { $0.state == .active || $0.state == .queued } }
    /// "Connected · 78%", with what is known.
    func phoneState(short: Bool) -> String {
        guard status?.connected == true else { return "Not connected" }
        var parts = [short ? "Connected" : "Connected over Wi-Fi, encrypted"]
        if let phone = phoneFeatures, let battery = phone.battery { parts.append((short ? "" : "Battery ") + "\(battery)%" + (phone.charging ? ", charging" : "")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Overview
struct OverviewPage: View {
    let model: Model
    private var connected: Bool { model.status?.connected == true }
    var body: some View {
        Form {
            if let calls = model.calls { CallSection(calls: calls) }
            Section {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        BidiText(model.status?.peer ?? "Phone").font(.title2.bold()).lineLimit(2)
                        HStack(spacing: 5) {
                            Circle().fill(connected ? Color.green : Color.secondary).frame(width: 7, height: 7).accessibilityHidden(true)
                            Text(connected ? model.phoneState(short: false) : "Waiting for phone").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button(model.ringTitle, systemImage: "bell.and.waves.left.and.right") { model.toggleRing() }.disabled(!connected)
                    Button("Send Files…", systemImage: "square.and.arrow.up") { model.chooseFiles() }
                }
                if let disk = model.disk {
                    Row("Open phone storage in Finder", disk.message.isEmpty ? "Deleted or replaced files move to “Wasla Trash” on the phone." : disk.message) {
                        if disk.busy { ProgressView().controlSize(.small) }
                        if disk.mounted != nil { Button("Eject", systemImage: "eject") { disk.eject() } }
                        Button("Open") { disk.open() }.disabled(!connected || disk.busy)
                    }
                }
                if let links = model.links {
                    Row("Send the browser page to the phone", links.message.isEmpty ? "Or the link you copied" : links.message) {
                        Button("Send") { links.send() }.disabled(!connected)
                    }
                }
            }
            if let screen = model.screen, screen.busy || !screen.message.isEmpty || screen.needsPairing || screen.open.contains(.screen) {
                Section("Phone Screen") {
                    if screen.open.contains(.screen) {
                        Row("The screen window is open", "Click and drag to touch, right-click or Escape for Back, ⌘V to paste.") { Button("Close") { screen.close(.screen) } }
                    }
                    MirrorStatus(mirror: screen)
                }
            }
            if let media = model.media { MediaSection(media: media, connected: connected) }
            if !model.phoneNotifications.isEmpty {
                Section {
                    ForEach(Array(model.phoneNotifications.prefix(3))) { item in
                        Row(title: item.title.isEmpty ? item.app : item.title, subtitle: item.text) { AppTile(data: item.icon, name: item.app) } trail: { NotificationAge(time: item.time) }
                    }
                } header: { SectionTitle("Notifications") { model.page = .notifications } }
            }
            if !model.transfers.isEmpty {
                Section {
                    ForEach(Array(model.transfers.suffix(5))) { TransferRow(transfer: $0, model: model) }
                } header: { SectionTitle("Transfers") { model.page = .transfers } }
            }
            Section { } footer: { Footnote("Drop files anywhere in this window to send them to Downloads on the phone.") }
        }
        .pageForm()
        .toolbar {
            if let screen = model.screen {
                ToolbarItem(placement: .primaryAction) {
                    Button { screen.show(.screen, title: "Phone screen") } label: { Label("Show Phone Screen", systemImage: "rectangle.on.rectangle").labelStyle(.titleAndIcon) }
                        .buttonStyle(.borderedProminent).disabled(!connected || screen.busy)
                }
            }
        }
    }
}
private struct SectionTitle: View {
    let title: String
    let all: () -> Void
    init(_ title: String, all: @escaping () -> Void) { self.title = title; self.all = all }
    var body: some View {
        HStack { Text(title); Spacer(); Button("Show All", action: all).buttonStyle(.link).font(.callout) }
    }
}
struct NotificationAge: View {
    let time: Int64
    var body: some View {
        if time > 0 { Text(Date(timeIntervalSince1970: Double(time) / 1000).formatted(.relative(presentation: .named, unitsStyle: .narrow))).font(.subheadline).foregroundStyle(.secondary) }
    }
}

// MARK: Notifications
struct NotificationsPage: View {
    let model: Model
    var body: some View {
        Group {
            if model.phoneNotifications.isEmpty { ContentUnavailableView("No Notifications", systemImage: "bell.slash", description: Text("New notifications from the phone appear here.")) }
            else {
                Form {
                    ForEach(model.phoneNotifications) { NotificationSection(notification: $0, model: model) }
                    Section { } footer: { Footnote("Dismissing here also dismisses on the phone.") }
                }.pageForm()
            }
        }.navigationSubtitle(model.phoneNotifications.isEmpty ? "" : model.phoneNotifications.count == 1 ? "1 notification" : "\(model.phoneNotifications.count) notifications")
    }
}
private struct NotificationSection: View {
    let notification: PhoneNotification
    let model: Model
    @State private var reply = ""
    private func send() {
        guard !reply.isEmpty else { return }
        model.server?.replyNotification(notification.key, text: reply); reply = ""
    }
    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                AppTile(data: notification.icon, name: notification.app)
                VStack(alignment: .leading, spacing: 2) {
                    BidiText(notification.title).font(.headline)
                    if !notification.text.isEmpty { BidiText(notification.text).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                NotificationAge(time: notification.time)
            }
            if notification.canReply {
                HStack(spacing: 8) {
                    ReplyMenu(replies: model.replies) { reply = $0 }
                    TextField("Reply", text: $reply, prompt: Text("Reply")).labelsHidden().textFieldStyle(.roundedBorder).onSubmit(send)
                    IconButton("paperplane.fill", "Send", action: send).disabled(reply.isEmpty)
                }
            }
        } header: {
            HStack {
                Text(notification.app)
                Spacer()
                Button("Dismiss") { model.server?.dismissNotification(notification.key) }.buttonStyle(.link).font(.callout)
            }
        }
    }
}

// MARK: Transfers
struct TransfersPage: View {
    let model: Model
    @State private var showHistory = false
    @State private var confirmClear = false
    var body: some View {
        Group {
            if showHistory { history }
            else if model.transfers.isEmpty { ContentUnavailableView("No Transfers", systemImage: "arrow.left.arrow.right", description: Text("Drop files on this window or on the menu bar icon.")) }
            else { Form { Section { ForEach(model.transfers) { TransferRow(transfer: $0, model: model) } } }.pageForm() }
        }
        .navigationSubtitle(model.running.isEmpty ? "Nothing in progress" : "\(model.running.count) in progress")
        .toolbar {
            ToolbarItem { Picker("Show", selection: $showHistory) { Text("Current").tag(false); Text("History").tag(true) }.pickerStyle(.segmented) }
            ToolbarItem(placement: .primaryAction) {
                if showHistory { Button("Clear History…") { confirmClear = true }.disabled(model.history.isEmpty) }
                else { Button("Clear Finished") { model.server?.clearFinishedTransfers() } }
            }
        }
        .confirmationDialog("Clear the transfer history? Files are not deleted.", isPresented: $confirmClear) { Button("Clear history", role: .destructive) { model.server?.clearHistory() } }
    }
    private var days: [(title: String, records: [TransferRecord])] {
        var result: [(title: String, records: [TransferRecord])] = []
        for record in model.history {
            let title = Calendar.current.isDateInToday(record.date) ? "Today" : Calendar.current.isDateInYesterday(record.date) ? "Yesterday" : record.date.formatted(date: .abbreviated, time: .omitted)
            if result.last?.title == title { result[result.count - 1].records.append(record) } else { result.append((title, [record])) }
        }
        return result
    }
    @ViewBuilder private var history: some View {
        if model.history.isEmpty { ContentUnavailableView("No History", systemImage: "clock", description: Text("Everything sent and received is listed here.")) }
        else {
            // A list, not a form: the history can be long.
            List { ForEach(days, id: \.records.first?.id) { day in Section(day.title) { ForEach(day.records) { HistoryRow(record: $0) } } } }
        }
    }
}

struct TransferRow: View {
    let transfer: Transfer
    let model: Model
    var state: String {
        switch transfer.state {
        case .queued: return model.status?.connected == true ? "Queued" : "Waiting for phone"
        case .active: return "Transferring"
        case .done: return "Finished"
        case .cancelled: return "Cancelled"
        case .failed(let reason):
            let messages = ["io": "Could not read or write the file", "not_found": "File not found", "changed": "File changed during transfer", "no_space": "Not enough disk space", "hash_mismatch": "File verification failed", "busy": "Phone is busy", "cancelled": "Cancelled by phone"]
            return "Failed: " + (messages[reason] ?? reason.replacingOccurrences(of: "_", with: " "))
        }
    }
    private var failed: Bool { if case .failed = transfer.state { true } else { false } }
    private var running: Bool { transfer.state == .active || transfer.state == .queued }
    var detail: String {
        let size = transfer.done == transfer.total ? Look.bytes(transfer.total) : "\(Look.bytes(transfer.done)) of \(Look.bytes(transfer.total))"
        return [size, transfer.direction == .incoming ? "From phone" : "To phone", state].joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Look.fileIcon(transfer.name)).resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(Look.fileName(transfer.name)).lineLimit(1).truncationMode(.middle).help(transfer.name)
                if running { ProgressView(value: Double(min(transfer.done, transfer.total)), total: Double(max(transfer.total, 1))).controlSize(.small) }
                Text(detail).font(.subheadline).foregroundStyle(failed ? Color.red : Color.secondary).lineLimit(2).monospacedDigit()
            }.frame(maxWidth: .infinity, alignment: .leading)
            switch transfer.state {
            case .queued, .active: IconButton("xmark", "Cancel") { model.server?.cancel(id: transfer.id) }
            case .done: if transfer.direction == .incoming, let url = transfer.finalPath { IconButton("magnifyingglass", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            default: EmptyView()
            }
        }
    }
}

struct HistoryRow: View {
    let record: TransferRecord
    private var detail: String {
        let result = record.outcome == "done" ? (record.direction == .incoming ? "Received" : "Sent")
            : record.outcome == "cancelled" ? "Cancelled" : "Failed"
        return [result, Look.bytes(record.size), record.date.formatted(date: .omitted, time: .shortened)].joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Look.fileIcon(record.name)).resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Look.fileName(record.name)).lineLimit(1).truncationMode(.middle).help(record.name)
                Text(detail).font(.subheadline).foregroundStyle(record.outcome == "failed" ? Color.red : Color.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if record.direction == .incoming, let path = record.path, FileManager.default.fileExists(atPath: path) {
                IconButton("magnifyingglass", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            }
        }
    }
}

// MARK: Pairing
/// The window before any phone is paired.
struct PairingPage: View {
    let model: Model
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Pair Your Phone").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Open Wasla on your phone, tap Scan QR Code, and point it at this code.")
                    .multilineTextAlignment(.center).frame(maxWidth: 380)
                QRCode(model: model)
                Text("Both devices on the same Wi-Fi. Everything is encrypted and stays on your network.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let error = model.error ?? model.status?.error { Note(text: error, symbol: "exclamationmark.triangle", error: true) }
            }.padding(40).frame(maxWidth: .infinity)
        }.defaultScrollAnchor(.center).navigationTitle("Wasla")
    }
}
struct QRCode: View {
    let model: Model
    var body: some View {
        if let uri = model.status?.uri, let qr = model.qr(uri) {
            // Whole multiples of the module size keep the code sharp. White in both appearances.
            Image(nsImage: qr).interpolation(.none).resizable().frame(width: qr.size.width * floor(216 / qr.size.width), height: qr.size.height * floor(216 / qr.size.height))
                .frame(width: 240, height: 240).background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityLabel("Pairing QR code")
        } else { ProgressView("Preparing pairing code…").frame(width: 240, height: 240) }
    }
}

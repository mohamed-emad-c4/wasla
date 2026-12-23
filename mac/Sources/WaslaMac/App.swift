import SwiftUI
import AppKit
import UserNotifications
import CoreImage.CIFilterBuiltins
import ServiceManagement
import WaslaCore

@MainActor @Observable final class Model {
    var status: ServerStatus?
    var error: String?
    var login = SMAppService.mainApp.status == .enabled
    var transfers: [Transfer] = []
    var phoneNotifications: [PhoneNotification] = []
    var section: Section = .home
    var openWindow: ((Section) -> Void)?
    var server: Server?
    var wake: NSObjectProtocol?
    var statusChanged: (() -> Void)?
    var notificationsBlocked = false
    var phoneFeatures: PhoneFeatures?
    var notifications: MacNotifications?
    var clipboard: ClipboardSync?
    var screen: PhoneMirror?
    var links: LinkSharing?
    var media: MediaControl?
    var gallery: Gallery?
    var remote: PhoneRemote?
    var calls: Calls?
    var texts: TextMessages?
    var disk: PhoneDisk?
    var phoneBook: PhoneBook?
    var editing: Editing?
    let replies = Replies()
    var history: [TransferRecord] = []
    var photoChoice = UserDefaults.standard.string(forKey: "photoChoice") ?? "ask" {
        didSet { UserDefaults.standard.set(photoChoice, forKey: "photoChoice") }
    }
    @ObservationIgnored private var wasConnected = false
    /// Files handed over one at a time (a drop) are sent, and asked about, together.
    @ObservationIgnored private var outbox: [(url: URL, folder: String?)] = []
    init() {
        do {
            server = try Server(transferUpdate: { [weak self] transfers in
                Task { @MainActor in self?.transfers = transfers }
            }) { [weak self] status in
                Task { @MainActor in self?.connectionChanged(status) }
            }
            if let server {
                clipboard = ClipboardSync(server: server)
                screen = PhoneMirror(server: server)
                links = LinkSharing(server: server)
                media = MediaControl(server: server)
                gallery = Gallery(server: server)
                remote = PhoneRemote(server: server)
                calls = Calls(server: server)
                texts = TextMessages(server: server)
                disk = PhoneDisk(server: server)
                phoneFeatures = PhoneFeatures(server: server)
                phoneBook = PhoneBook(server: server)
                editing = Editing(server: server, peer: { [weak self] in self?.status?.peer }, connected: { [weak self] in self?.status?.connected == true })
                notifications = MacNotifications(server: server) { [weak self] blocked in Task { @MainActor in self?.notificationsBlocked = blocked } }
                notifications?.setReplies(replies.list)
                replies.changed = { [weak self] list in self?.notifications?.setReplies(list) }
                server.onHistory { [weak self] records in Task { @MainActor in self?.history = records } }
            }
            server?.onNotificationList { [weak self] list in Task { @MainActor in self?.phoneNotifications = list } }
            server?.start()
            wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.server?.recover() } }
        } catch { self.error = error.localizedDescription }
    }
    private func connectionChanged(_ next: ServerStatus) {
        status = next
        if !next.connected { calls?.disconnected(); texts?.disconnected(); phoneBook?.disconnected(); disk?.eject() }
        if next.connected && !wasConnected { editing?.reconnected() }
        wasConnected = next.connected
        statusChanged?()
    }
    /// From Calls and Contacts: a new message to this number.
    func message(_ number: String) { texts?.compose(to: number); section = .messages }
    func send(_ urls: [URL], toFolder folder: String? = nil) {
        guard status?.peer != nil else { error = "Pair a phone before sending files."; return }
        guard !urls.isEmpty else { return }
        error = nil
        let first = outbox.isEmpty
        outbox += urls.map { ($0, folder) }
        // A timer, not a dispatch block: the question below must not hold up the rest of the app.
        if first { Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.flush() } } }
    }
    private func flush() {
        let batch = outbox; outbox = []
        for folder in Set(batch.map(\.folder)) { deliver(batch.filter { $0.folder == folder }.map(\.url), folder) }
    }
    private func deliver(_ urls: [URL], _ folder: String?) {
        guard let server else { return }
        guard urls.contains(where: PhotoConvert.isPhoto) else { server.send(urls: urls, toFolder: folder); return }
        guard let size = PhotoSize(rawValue: photoChoice) ?? askPhotoSize() else { return }
        guard size != .original else { server.send(urls: urls, toFolder: folder); return }
        let target = server.convertedFolder
        Task {
            let prepared = await Task.detached { () -> (urls: [URL], failed: Int) in
                var failed = 0
                let urls = urls.map { url in
                    do { return try PhotoConvert.prepare(url, size: size, in: target) } catch { failed += 1; return url }
                }
                return (urls, failed)
            }.value
            if prepared.failed > 0 { error = "\(prepared.failed) photo(s) could not be converted and are sent as they are." }
            server.send(urls: prepared.urls, toFolder: folder)
        }
    }
    /// Nil when the user cancels the whole send.
    private func askPhotoSize() -> PhotoSize? {
        let alert = NSAlert()
        alert.messageText = "How should the photos be sent?"
        alert.informativeText = "Your originals on the Mac are not changed. You can set a fixed choice in Settings."
        for size in PhotoSize.allCases { alert.addButton(withTitle: size.title) }
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return PhotoSize.allCases.indices.contains(index) ? PhotoSize.allCases[index] : nil
    }
    func chooseFiles() {
        guard status?.peer != nil else { error = "Pair a phone before sending files."; return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { send(panel.urls) }
    }
    func setLogin(_ value: Bool) {
        do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; login = SMAppService.mainApp.status == .enabled }
        catch { self.error = error.localizedDescription }
    }
    func qr(_ uri: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(uri.utf8); f.correctionLevel = "M"
        guard let o = f.outputImage, let cg = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

// Transparent overlay on the status button: the button draws the icon, this takes drops and clicks.
@MainActor final class DropView: NSView {
    var onDrop: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    private var highlighted = false { didSet { needsDisplay = true } }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return [] }
        highlighted = true; return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { highlighted = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlighted = false
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        onDrop?(urls); return !urls.isEmpty
    }
    override func draw(_ dirtyRect: NSRect) {
        guard highlighted else { return }
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    let popover = NSPopover()
    var item: NSStatusItem?
    var window: NSWindow?
    var initialStatus = true
    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); self.item = item
        guard let button = item.button else { return }
        let image = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "link.circle", accessibilityDescription: "Wasla")
        image?.isTemplate = true; button.image = image
        button.target = self; button.action = #selector(togglePopover)
        let drop = DropView(frame: button.bounds); drop.autoresizingMask = [.width, .height]
        drop.registerForDraggedTypes([.fileURL])
        drop.onClick = { [weak self] in self?.togglePopover() }
        drop.onDrop = { [weak self] urls in self?.model.send(urls); self?.showPopover() }
        button.addSubview(drop)
        popover.behavior = .transient
        let host = NSHostingController(rootView: ContentView(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        model.openWindow = { [weak self] section in self?.showWindow(section) }
        model.statusChanged = { [weak self, weak button] in
            guard let self else { return }
            button?.appearsDisabled = self.model.status?.connected != true
            if self.initialStatus, self.model.status != nil { self.initialStatus = false; if self.model.status?.peer != nil { self.showWindow(.home) } }
        }
        model.statusChanged?()
        model.screen?.timeIsUp = { [weak self] live in self?.showTimeIsUp(live) }
        model.notifications?.liveAnswer = { [weak self] live, answer in
            guard let self, let screen = self.model.screen else { return }
            if let minutes = Double(answer) { screen.keep(live, until: Date().addingTimeInterval(minutes * 60)) }
            else if answer == "off" { screen.turnOff(live) }
            else { self.showWindow(live == .camera ? .camera : .microphone) }
        }
        model.screen?.liveStateChanged = { [weak button, weak self] camera, microphone in
            button?.imagePosition = .imageLeading
            button?.title = self?.model.screen?.menuTitle ?? ""
            button?.toolTip = camera && microphone ? "The phone camera and microphone are on" : camera ? "The phone camera is on" : microphone ? "The phone microphone is on" : nil
        }
    }
    /// Without a banner to answer, the page with the question comes forward.
    private func showTimeIsUp(_ live: Live) {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let banner = settings.authorizationStatus == .authorized && settings.alertStyle != .none
            if !banner { Task { @MainActor in self?.showWindow(live == .camera ? .camera : .microphone) } }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { model.disk?.eject(); model.screen?.closeAll() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(model.section); return false }
    func showWindow(_ section: Section) {
        model.section = section; popover.performClose(nil)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Wasla"; w.isReleasedWhenClosed = false; w.delegate = self
            w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
            w.contentViewController = NSHostingController(rootView: MainWindow(model: model)); w.center(); window = w
        }
        NSApp.setActivationPolicy(.regular); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc func togglePopover() { if popover.isShown { popover.performClose(nil) } else { showPopover() } }
    func showPopover() {
        guard let button = item?.button, !popover.isShown else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) { NSApp.setActivationPolicy(.accessory) }
}

struct ContentView: View {
    @Bindable var model: Model
    private var connected: Bool { model.status?.connected == true }
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                IconTile(symbol: "iphone", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.status?.peer ?? "No phone paired").font(.system(size: 15, weight: .bold)).lineLimit(1)
                    Text(connected ? "Connected" : "Waiting for phone").font(.system(size: 12, weight: .semibold)).foregroundStyle(connected ? Theme.ok : Theme.mute)
                }
                Spacer(minLength: 0)
                BatteryLabel(model: model, short: true)
            }.card(padding: 14)
            if model.status?.peer == nil { PairingView(model: model).card() }
            if let calls = model.calls { CallCard(calls: calls) }
            DropZone(text: "Drop files to send to phone", compact: false)
            let running = model.transfers.filter { $0.state == .active || $0.state == .queued }
            if !running.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(running.prefix(3))) { transfer in TransferRow(transfer: transfer, model: model) }
                    if running.count > 3 { Text("\(running.count - 3) more waiting").font(.system(size: 12)).foregroundStyle(Theme.mute) }
                }.card(padding: 14)
            }
            VStack(spacing: 0) {
                if let screen = model.screen { MenuRow(title: "Show phone screen", symbol: "rectangle.on.rectangle") { screen.show(.screen, title: "Phone screen"); model.openWindow?(.home) }.disabled(!connected) }
                if let links = model.links { MenuRow(title: "Send browser page to phone", symbol: "link") { links.send() }.disabled(!connected) }
                if let screen = model.screen, screen.open.contains(.camera) { MenuRow(title: "Turn camera off" + screen.timeLeft(.camera), symbol: "video.slash") { screen.close(.camera) } }
                if let screen = model.screen, screen.microphoneOn { MenuRow(title: "Turn microphone off" + screen.timeLeft(.microphone), symbol: "mic.slash") { screen.stopMicrophone() } }
                MenuRow(title: model.ringTitle, symbol: "bell.and.waves.left.and.right") { model.toggleRing() }.disabled(!connected)
                MenuRow(title: "Browse phone files", symbol: "folder") { model.openWindow?(.files) }
                MenuRow(title: "Open Wasla", symbol: "house") { model.openWindow?(.home) }
                MenuRow(title: "Settings…", symbol: "gearshape") { model.openWindow?(.settings) }
            }.card(padding: 6)
            if let links = model.links, !links.message.isEmpty { Note(text: links.message) }
            if let error = model.error ?? model.status?.error { Note(text: error, symbol: "exclamationmark.triangle", color: Theme.danger) }
            if model.notificationsBlocked { Note(text: "Notifications are off. Allow Wasla in System Settings, Notifications.", symbol: "bell.slash") }
            Button("Quit Wasla") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.mute).padding(.vertical, 4)
        }
        .padding(14).frame(width: 360)
        .foregroundStyle(Theme.ink)
        .background(Backdrop())
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for provider in providers { _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.send([url]) } } } }
            return !providers.isEmpty
        }
    }
}
private struct MenuRow: View {
    let title, symbol: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 20)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.mute)
            }
            .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
            .background(hovering && enabled ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconTile(symbol: transfer.direction == .incoming ? "arrow.down" : "arrow.up", size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(transfer.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text("\(transfer.direction == .incoming ? "From phone" : "To phone") · \(ByteCountFormatter.string(fromByteCount: transfer.done, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: transfer.total, countStyle: .file)) · \(state)")
                        .font(.system(size: 12)).foregroundStyle(failed ? Theme.danger : Theme.mute).lineLimit(2)
                }
                Spacer(minLength: 0)
                switch transfer.state {
                case .queued, .active: Button { model.server?.cancel(id: transfer.id) } label: { Image(systemName: "xmark") }.buttonStyle(.pill).help("Cancel").accessibilityLabel("Cancel")
                case .done: if transfer.direction == .incoming, let url = transfer.finalPath { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.pill) }
                default: EmptyView()
                }
            }
            ProgressBar(value: transfer.total > 0 ? Double(transfer.done) / Double(transfer.total) : (transfer.state == .done ? 1 : 0))
        }
    }
}
@main struct WaslaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Settings { EmptyView() }.commands {
            CommandGroup(replacing: .appSettings) { Button("Settings…") { delegate.showWindow(.settings) }.keyboardShortcut(",") }
            CommandGroup(replacing: .newItem) { Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w") }
        }
    }
}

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
    var page: Page = .overview
    var openWindow: ((Page) -> Void)?
    var openSettings: (() -> Void)?
    var server: Server?
    var wake: NSObjectProtocol?
    var statusChanged: (() -> Void)?
    var notificationsBlocked = false
    var phoneFeatures: PhoneFeatures?
    var notifications: MacNotifications?
    var clipboard: ClipboardSync?
    var codes: CodeCopier?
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
                codes = CodeCopier(server: server)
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
    func message(_ number: String) { texts?.compose(to: number); page = .messages }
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
    /// From Finder's right click. Says what happens, because no window is in front.
    func sendFromFinder(_ urls: [URL], attempt: Int = 0) {
        // The click can be what starts the app: wait for the server to say whether a phone is paired.
        if status == nil, attempt < 20 {
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.sendFromFinder(urls, attempt: attempt + 1) } }
            return
        }
        guard status?.peer != nil else { notify("Nothing was sent", "Pair a phone before sending files.", id: "wasla-send"); return }
        let what = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
        if status?.connected == true { notify("Sending to your phone", what, id: "wasla-send") }
        else { notify("Waiting for your phone", "\(what) will be sent when it connects.", id: "wasla-send") }
        send(urls)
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
    private lazy var statusMenu = StatusMenu(model: model)
    var item: NSStatusItem?
    var window: NSWindow?
    var settings: NSWindow?
    var initialStatus = true
    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); self.item = item
        guard let button = item.button else { return }
        let image = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "link.circle", accessibilityDescription: "Wasla")
        image?.isTemplate = true; button.image = image
        button.target = self; button.action = #selector(openMenu)
        let drop = DropView(frame: button.bounds); drop.autoresizingMask = [.width, .height]
        drop.registerForDraggedTypes([.fileURL])
        drop.onClick = { [weak self] in self?.openMenu() }
        drop.onDrop = { [weak self] urls in
            self?.model.send(urls)
            // The menu shows what is being sent. After the send has started: a menu holds the run loop.
            Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.openMenu() } }
        }
        button.addSubview(drop)
        model.openWindow = { [weak self] page in self?.showWindow(page) }
        model.openSettings = { [weak self] in self?.showSettings() }
        model.statusChanged = { [weak self, weak button] in
            guard let self else { return }
            button?.appearsDisabled = self.model.status?.connected != true
            if self.initialStatus, self.model.status != nil { self.initialStatus = false; if self.model.status?.peer != nil { self.showWindow(.overview) } }
        }
        model.statusChanged?()
        NSApp.servicesProvider = self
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
    /// "Send to Phone with Wasla" in Finder's right-click menu (NSServices in Info.plist).
    @objc func sendToPhone(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty { error.pointee = "No files to send." } else { model.sendFromFinder(urls) }
    }
    /// Without a banner to answer, the page with the question comes forward.
    private func showTimeIsUp(_ live: Live) {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let banner = settings.authorizationStatus == .authorized && settings.alertStyle != .none
            if !banner { Task { @MainActor in self?.showWindow(live == .camera ? .camera : .microphone) } }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { model.disk?.eject(); model.screen?.closeAll() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(model.page); return false }
    func showWindow(_ page: Page) {
        model.page = page
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Wasla"; w.isReleasedWhenClosed = false; w.delegate = self
            w.toolbarStyle = .unified
            let host = NSHostingController(rootView: MainWindow(model: model))
            // The page's title, search field and buttons live in the window's own toolbar.
            host.sceneBridgingOptions = [.toolbars, .title]
            w.contentViewController = host; w.setContentSize(NSSize(width: 1100, height: 740)); w.center(); window = w
        }
        bringForward(window)
    }
    func showSettings() {
        if settings == nil { settings = makeSettingsWindow(model: model); settings?.delegate = self }
        bringForward(settings)
    }
    private func bringForward(_ window: NSWindow?) { NSApp.setActivationPolicy(.regular); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func openMenu() {
        guard let item else { return }
        item.menu = statusMenu.menu
        item.button?.performClick(nil)
        // Taken off again, so the next drag still reaches the button.
        item.menu = nil
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        if ![window, settings].contains(where: { $0 !== closing && $0?.isVisible == true }) { NSApp.setActivationPolicy(.accessory) }
    }
}

@main struct WaslaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Settings { EmptyView() }.commands {
            CommandGroup(replacing: .appSettings) { Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",") }
            CommandGroup(replacing: .newItem) { Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w") }
        }
    }
}

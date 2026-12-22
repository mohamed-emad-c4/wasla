import SwiftUI
import AppKit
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
    init() {
        do {
            server = try Server(transferUpdate: { [weak self] transfers in
                Task { @MainActor in self?.transfers = transfers }
            }) { [weak self] status in
                Task { @MainActor in self?.status = status; if !status.connected { self?.calls?.disconnected(); self?.texts?.disconnected(); self?.disk?.eject() }; self?.statusChanged?() }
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
                notifications = MacNotifications(server: server) { [weak self] blocked in Task { @MainActor in self?.notificationsBlocked = blocked } }
            }
            server?.onNotificationList { [weak self] list in Task { @MainActor in self?.phoneNotifications = list } }
            server?.start()
            wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.server?.recover() } }
        } catch { self.error = error.localizedDescription }
    }
    func send(_ urls: [URL]) {
        guard status?.peer != nil else { error = "Pair a phone before sending files."; return }
        guard !urls.isEmpty else { return }
        error = nil; server?.send(urls: urls)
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
    }
    func applicationWillTerminate(_ notification: Notification) { model.disk?.eject(); model.screen?.closeAll() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(model.section); return false }
    func showWindow(_ section: Section) {
        model.section = section; popover.performClose(nil)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Wasla"; w.isReleasedWhenClosed = false; w.delegate = self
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
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Wasla").font(.headline)
            Text(model.status?.peer ?? "No phone paired").font(.headline)
            Text(model.status?.connected == true ? "Connected" : "Waiting for phone")
            if model.status?.peer == nil { PairingView(model: model) }
            if let calls = model.calls { CallCard(calls: calls) }
            PhoneFeaturesView(model: model)
            Text("Drop files to send to phone").frame(maxWidth: .infinity, minHeight: 65).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            let running = model.transfers.filter { $0.state == .active || $0.state == .queued }
            ForEach(Array(running.prefix(3))) { transfer in TransferRow(transfer: transfer, model: model) }
            if running.count > 3 { Text("\(running.count - 3) more waiting").font(.caption) }
            if let screen = model.screen { Button("Show phone screen") { screen.show(.screen, title: "Phone screen"); model.openWindow?(.home) }.disabled(model.status?.connected != true) }
            if let links = model.links { Button("Send browser page to phone") { links.send() }.disabled(model.status?.connected != true); if !links.message.isEmpty { Text(links.message).font(.caption).fixedSize(horizontal: false, vertical: true) } }
            Button("Browse phone files") { model.openWindow?(.files) }
            Button("Open Wasla") { model.openWindow?(.home) }
            Button("Settings…") { model.openWindow?(.settings) }
            if let error = model.error ?? model.status?.error { Text(error).foregroundStyle(.red) }
            if model.notificationsBlocked { Text("Notifications are off. Allow Wasla in System Settings, Notifications.").fixedSize(horizontal: false, vertical: true) }
            Divider()
            Button("Quit Wasla") { NSApplication.shared.terminate(nil) }
        }.padding().frame(width: 320)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for provider in providers { _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.send([url]) } } } }
            return !providers.isEmpty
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
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(transfer.name).lineLimit(1)
            Text(transfer.direction == .incoming ? "From phone" : "To phone").font(.caption)
            ProgressView(value: transfer.total > 0 ? min(1, Double(transfer.done) / Double(transfer.total)) : (transfer.state == .done ? 1 : 0))
            Text("\(ByteCountFormatter.string(fromByteCount: transfer.done, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: transfer.total, countStyle: .file)) · \(state)").font(.caption)
            switch transfer.state {
            case .queued, .active: Button("Cancel") { model.server?.cancel(id: transfer.id) }
            case .done: if transfer.direction == .incoming, let url = transfer.finalPath { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            default: EmptyView()
            }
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

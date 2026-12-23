import AppKit
import WaslaCore

private final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, key: String = "", enabled: Bool = true, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: enabled ? #selector(fire) : nil, keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}

/// The menu under the menu bar icon: what is running first, then the commands.
@MainActor final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let model: Model
    private var refresh: Timer?
    /// What the open menu shows that changes by itself, so only that is rewritten.
    private var live: [(item: NSMenuItem, text: () -> String)] = []
    init(model: Model) {
        self.model = model
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }
    func menuNeedsUpdate(_ menu: NSMenu) { build() }
    func menuWillOpen(_ menu: NSMenu) {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.live.forEach { $0.item.title = $0.text() } } }
        // Common modes: the run loop is tracking the menu while it is open.
        RunLoop.main.add(timer, forMode: .common); refresh = timer
    }
    func menuDidClose(_ menu: NSMenu) { refresh?.invalidate(); refresh = nil }

    private func text(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""); item.isEnabled = false; return item
    }
    private func command(_ title: String, key: String = "", enabled: Bool = true, run: @escaping () -> Void) {
        let item = ActionItem(title, key: key, enabled: enabled, run: run); item.isEnabled = enabled; menu.addItem(item)
    }
    private func separator() { if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) } }
    private static func short(_ text: String, _ limit: Int = 44) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 17)) + "…" + String(text.suffix(16))
    }
    /// A long line is wrapped instead of making the menu as wide as the sentence.
    private func message(_ text: String, error: Bool = false) {
        var lines: [String] = []
        for word in text.split(separator: " ") {
            if let last = lines.last, last.count + word.count < 44 { lines[lines.count - 1] = last + " " + word } else { lines.append(String(word)) }
        }
        for line in lines {
            let item = self.text(line)
            if error { item.attributedTitle = NSAttributedString(string: line, attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.menuFont(ofSize: 0)]) }
            menu.addItem(item)
        }
    }

    private func build() {
        menu.removeAllItems(); live = []
        let connected = model.status?.connected == true
        let peer = model.status?.peer
        let header = text(Self.short(peer ?? "No phone paired"))
        header.subtitle = peer == nil ? "Open Wasla to pair one" : connected ? model.phoneState(short: true) : "Waiting for phone"
        menu.addItem(header)
        separator()
        if let screen = model.screen {
            if screen.open.contains(.camera) {
                let title = { "Turn Camera Off" + screen.timeLeft(.camera) }
                let item = ActionItem(title()) { screen.close(.camera) }; menu.addItem(item); live.append((item, title))
            }
            if screen.microphoneOn {
                let title = { "Turn Microphone Off" + screen.timeLeft(.microphone) }
                let item = ActionItem(title()) { screen.stopMicrophone() }; menu.addItem(item); live.append((item, title))
            }
            separator()
        }
        if let calls = model.calls, let call = calls.state {
            let item = text(Self.short(call.caller.isEmpty ? "Unknown caller" : call.caller))
            item.subtitle = call.ringing ? "Incoming call" : "On a call"
            menu.addItem(item)
            if call.ringing {
                command("Reject") { calls.send("reject") }
                command("Silence") { calls.send("silence") }
            }
            if !calls.message.isEmpty { message(calls.message, error: true) }
            separator()
        }
        let running = model.running
        for transfer in running.prefix(3) {
            let item = NSMenuItem(title: Look.fileName(Self.short(transfer.name, 36)), action: nil, keyEquivalent: "")
            item.toolTip = transfer.name
            let id = transfer.id
            let subtitle = { [model] () -> String in
                guard let now = model.transfers.first(where: { $0.id == id }) else { return "" }
                let percent = now.total > 0 ? Int(Double(now.done) / Double(now.total) * 100) : 0
                let direction = now.direction == .incoming ? "Receiving" : "Sending"
                return now.state == .active ? "\(direction) · \(percent)%" : now.state == .queued ? "Waiting" : now.state == .done ? "Finished" : "Stopped"
            }
            item.subtitle = subtitle()
            let actions = NSMenu()
            actions.addItem(ActionItem("Cancel") { [model] in model.server?.cancel(id: id) })
            item.submenu = actions
            menu.addItem(item)
            live.append((item, { item.subtitle = subtitle(); return item.title }))
        }
        if running.count > 3 { menu.addItem(text("\(running.count - 3) more waiting")) }
        separator()
        if peer == nil { command("Pair Phone…") { [model] in model.openWindow?(.overview) } }
        if let screen = model.screen { command("Show Phone Screen", enabled: connected) { [model] in screen.show(.screen, title: "Phone screen"); model.openWindow?(.overview) } }
        command("Send Files…", enabled: peer != nil) { [model] in model.chooseFiles() }
        if let links = model.links { command("Send Browser Page to Phone", enabled: connected) { links.send() } }
        command(model.ringTitle, enabled: connected) { [model] in model.toggleRing() }
        command("Browse Phone Files", enabled: peer != nil) { [model] in model.openWindow?(.files) }
        separator()
        if let links = model.links, !links.message.isEmpty { message(links.message); separator() }
        if let error = model.error ?? model.status?.error { message(error, error: true); separator() }
        if model.notificationsBlocked { message("Notifications are off. Allow Wasla in System Settings, Notifications."); separator() }
        command("Open Wasla") { [model] in model.openWindow?(model.page) }
        command("Settings…", key: ",") { [model] in model.openSettings?() }
        command("Quit Wasla", key: "q") { NSApplication.shared.terminate(nil) }
    }
}

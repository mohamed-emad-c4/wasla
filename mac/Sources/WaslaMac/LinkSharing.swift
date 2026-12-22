import AppKit
import Observation
import WaslaCore

/// Sends the page open in the browser to the phone, and opens links the phone shares.
@MainActor @Observable final class LinkSharing {
    private(set) var message = ""
    private let server: Server
    private var browser: String?
    private static let browsers = ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac"]

    init(server: Server) {
        self.server = server
        server.onFeatureMessage { type, data in
            guard type == "link_open", let wire = try? JSONDecoder().decode(LinkWire.self, from: data), let url = LinkWire.webURL(wire.url) else { return }
            Task { @MainActor in _ = NSWorkspace.shared.open(url) }
        }
        // Wasla is in front when the button is clicked, so remember which browser was used last.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if let id, Self.browsers.contains(id) { self?.browser = id } }
        }
    }
    /// The browser page first; the copied link when there is no browser page to read.
    func send() {
        let page = browserPage()
        let copied = NSPasteboard.general.string(forType: .string)
        guard let wire = page.flatMap({ LinkWire($0) }) ?? copied.flatMap({ LinkWire($0) }) else {
            message = "No page found. Allow Wasla to control your browser, or copy a link first."
            return
        }
        server.sendFeature(wire)
        message = "Link sent. Tap the notification on the phone to open it."
    }
    private func browserPage() -> String? {
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        guard let id = [browser].compactMap({ $0 }).first(where: running.contains) ?? Self.browsers.first(where: running.contains) else { return nil }
        let expression = id == "com.apple.Safari" ? "URL of front document" : "URL of active tab of front window"
        var error: NSDictionary?
        return NSAppleScript(source: "tell application id \"\(id)\" to get \(expression)")?.executeAndReturnError(&error).stringValue
    }
}

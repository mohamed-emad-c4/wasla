import AppKit
import Observation
import WaslaCore

/// Mac to phone is automatic; phone to Mac arrives when the user taps on the phone.
@MainActor @Observable final class ClipboardSync {
    private(set) var enabled = !UserDefaults.standard.bool(forKey: "clipboardOff")
    private(set) var note = ""
    private let server: Server
    private var seen = NSPasteboard.general.changeCount
    private var timer: Timer?
    // Password managers mark what must not be copied elsewhere.
    private let hidden = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"].map(NSPasteboard.PasteboardType.init(rawValue:))

    init(server: Server) {
        self.server = server
        server.onFeatureMessage { [weak self] type, data in
            guard type == "clip_set", let wire = try? JSONDecoder().decode(ClipboardWire.self, from: data), !wire.text.isEmpty else { return }
            Task { @MainActor in self?.receive(wire.text) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
    }
    func setEnabled(_ value: Bool) {
        enabled = value; UserDefaults.standard.set(!value, forKey: "clipboardOff")
        seen = NSPasteboard.general.changeCount
    }
    private func receive(_ text: String) {
        guard enabled else { return }
        let board = NSPasteboard.general
        board.clearContents(); board.setString(text, forType: .string)
        seen = board.changeCount
        note = "Clipboard received from phone."
    }
    private func poll() {
        let board = NSPasteboard.general
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        guard enabled, !(board.types ?? []).contains(where: hidden.contains), let text = board.string(forType: .string) else { return }
        if let wire = ClipboardWire(text) { note = ""; server.sendFeature(wire) }
        else if !text.isEmpty { note = "The copied text is too long to send to the phone." }
    }
}

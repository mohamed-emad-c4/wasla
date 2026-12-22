import AppKit
import ApplicationServices
import Observation
import WaslaCore

/// The phone as a remote: volume through AppleScript, slides through arrow keys.
@MainActor @Observable final class PhoneRemote {
    private(set) var enabled = !UserDefaults.standard.bool(forKey: "remoteOff")
    private(set) var needsAccessibility = false
    init(server: Server) {
        server.onFeatureMessage { [weak self] type, data in
            guard type == "remote", let wire = try? JSONDecoder().decode(ActionWire.self, from: data) else { return }
            Task { @MainActor in self?.perform(wire.action) }
        }
    }
    func setEnabled(_ value: Bool) { enabled = value; UserDefaults.standard.set(!value, forKey: "remoteOff") }
    private func perform(_ action: String) {
        guard enabled else { return }
        switch action {
        case "volume_up": script("set volume output volume ((output volume of (get volume settings)) + 6)")
        case "volume_down": script("set volume output volume ((output volume of (get volume settings)) - 6)")
        case "mute": script("set volume output muted (not (output muted of (get volume settings)))")
        case "next": key(124)
        case "previous": key(123)
        case "play_pause": key(49)
        default: break
        }
    }
    private func script(_ source: String) { var error: NSDictionary?; NSAppleScript(source: source)?.executeAndReturnError(&error) }
    /// Pressing keys in another app needs the Accessibility permission; macOS asks the first time.
    private func key(_ code: CGKeyCode) {
        needsAccessibility = !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        guard !needsAccessibility else { return }
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap) }
    }
}

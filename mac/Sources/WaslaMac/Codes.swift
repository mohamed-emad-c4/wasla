import AppKit
import Observation
import UserNotifications
import WaslaCore

/// Puts the verification code that reached the phone on the Mac's clipboard.
@MainActor @Observable final class CodeCopier {
    private(set) var enabled = !UserDefaults.standard.bool(forKey: "codesOff")
    private var filter = CodeFilter()

    init(server: Server) {
        server.onFeatureMessage { [weak self] type, data in
            guard type == "otp", let code = try? JSONDecoder().decode(OneTimeCode.self, from: data) else { return }
            Task { @MainActor in self?.receive(code) }
        }
    }
    func setEnabled(_ value: Bool) { enabled = value; UserDefaults.standard.set(!value, forKey: "codesOff") }
    private func receive(_ code: OneTimeCode) {
        guard enabled, filter.accept(code) else { return }
        // The concealed mark keeps clipboard managers, and Wasla's own clipboard sharing, away from it.
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let board = NSPasteboard.general
        board.declareTypes([.string, concealed], owner: nil)
        board.setString(code.code, forType: .string)
        board.setString("", forType: concealed)
        notify("Code \(code.code) copied", code.from.isEmpty ? "Ready to paste." : "From \(code.from). Ready to paste.", id: "wasla-code")
    }
}

/// A short notice from Wasla itself; one with the same id replaces the last.
func notify(_ title: String, _ body: String, id: String) {
    guard Bundle.main.bundleIdentifier != nil else { return }
    let content = UNMutableNotificationContent(); content.title = title; content.body = body
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
}

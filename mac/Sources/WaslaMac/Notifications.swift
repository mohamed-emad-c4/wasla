import Foundation
import UserNotifications
import WaslaCore

/// Shows the phone's notifications as macOS notifications and sends the user's actions back.
final class MacNotifications: NSObject, UNUserNotificationCenterDelegate, Sendable {
    private let server: Server

    init?(server: Server, blocked: @escaping @Sendable (Bool) -> Void) {
        // UNUserNotificationCenter needs an app bundle; `swift run` has none.
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        self.server = server
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let dismiss = UNNotificationAction(identifier: "dismiss", title: "Dismiss", options: [])
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [], textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        let reject = UNNotificationAction(identifier: "reject", title: "Reject", options: [.destructive])
        let silence = UNNotificationAction(identifier: "silence", title: "Silence", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "call", actions: [reject, silence], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "phone", actions: [dismiss], intentIdentifiers: [], options: [.customDismissAction]),
            UNNotificationCategory(identifier: "phone.reply", actions: [reply, dismiss], intentIdentifiers: [], options: [.customDismissAction]),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in blocked(!granted) }
        server.onNotification { [weak self] event in self?.handle(event) }
    }

    private func handle(_ event: PhoneEvent) {
        let center = UNUserNotificationCenter.current()
        switch event {
        case .show(let n):
            let content = UNMutableNotificationContent()
            content.title = n.title.isEmpty ? n.app : n.title
            if !n.title.isEmpty { content.subtitle = n.app }
            content.body = n.text
            content.threadIdentifier = n.pkg
            content.categoryIdentifier = n.canReply ? "phone.reply" : "phone"
            content.userInfo = ["phone": true]
            if let icon = n.icon, let attachment = Self.attachment(icon) { content.attachments = [attachment] }
            if n.quiet { content.interruptionLevel = .passive } else { content.sound = .default }
            center.add(UNNotificationRequest(identifier: n.key, content: content, trigger: nil))
        case .remove(let key):
            center.removePendingNotificationRequests(withIdentifiers: [key])
            center.removeDeliveredNotifications(withIdentifiers: [key])
        case .keep(let keys):
            center.getDeliveredNotifications { delivered in
                let gone = delivered.filter { $0.request.content.userInfo["phone"] != nil && !keys.contains($0.request.identifier) }
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: gone.map(\.request.identifier))
            }
        case .replyFailed(let n):
            let content = UNMutableNotificationContent()
            content.title = "Reply not sent"
            content.body = n.map { "Open \($0.app) on your phone to answer \($0.title)." } ?? "Open the app on your phone to answer."
            content.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// macOS moves an attached file into its own store, so each notification gets a fresh copy.
    private static func attachment(_ png: Data) -> UNNotificationAttachment? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-icon-" + UUID().uuidString + ".png")
        do {
            try png.write(to: url)
            return try UNNotificationAttachment(identifier: "icon", url: url, options: nil)
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        if request.content.userInfo["phone"] != nil {
            switch response.actionIdentifier {
            case "reply": if let text = (response as? UNTextInputNotificationResponse)?.userText { server.replyNotification(request.identifier, text: text) }
            case "dismiss", UNNotificationDismissActionIdentifier: server.dismissNotification(request.identifier)
            default: break
            }
        }
        if request.content.userInfo["call"] != nil && ["reject", "silence"].contains(response.actionIdentifier) {
            server.sendFeature(ActionWire(type: "call_cmd", action: response.actionIdentifier))
        }
        completionHandler()
    }
}

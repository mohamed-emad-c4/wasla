import SwiftUI
import UserNotifications
import WaslaCore

/// Who is calling the phone, with reject and silence.
@MainActor @Observable final class Calls {
    static let notification = "wasla-call"
    private(set) var state: CallStateWire?
    private(set) var message = ""
    private let server: Server
    init(server: Server) {
        self.server = server
        server.onFeatureMessage { [weak self] type, data in
            if type == "call_state", let state = try? JSONDecoder().decode(CallStateWire.self, from: data) { Task { @MainActor in self?.receive(state) } }
            else if type == "call_result", let result = try? JSONDecoder().decode(CallResultWire.self, from: data), !result.ok {
                Task { @MainActor in self?.message = result.action == "reject" ? "The phone could not reject the call." : "The phone could not silence the ringing." }
            }
        }
    }
    func send(_ action: String) { message = ""; server.sendFeature(ActionWire(type: "call_cmd", action: action)) }
    /// The call notification cannot outlive the connection that would remove it.
    func disconnected() { if state != nil { receive(CallStateWire(ringing: false, active: false, caller: "")) } }
    private func receive(_ next: CallStateWire) {
        let previous = state
        state = next.ringing || next.active ? next : nil
        if state == nil { message = "" }
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        if next.ringing {
            if previous?.ringing == true && previous?.caller == next.caller { return }
            let content = UNMutableNotificationContent()
            content.title = "Incoming call"
            content.body = next.caller.isEmpty ? "Unknown caller" : next.caller
            // A name arriving a moment after the ringing replaces the notification without a second sound.
            if previous?.ringing != true { content.sound = .default }
            content.categoryIdentifier = "call"
            content.userInfo = ["call": true]
            center.add(UNNotificationRequest(identifier: Self.notification, content: content, trigger: nil))
        } else {
            center.removeDeliveredNotifications(withIdentifiers: [Self.notification])
            center.removePendingNotificationRequests(withIdentifiers: [Self.notification])
        }
    }
}

struct CallSection: View {
    let calls: Calls
    var body: some View {
        if let state = calls.state {
            Section {
                Row(title: state.caller.isEmpty ? "Unknown caller" : state.caller, subtitle: state.ringing ? "Incoming call on your phone" : "On a call") {
                    Avatar(name: state.caller)
                } trail: {
                    if state.ringing {
                        Button("Reject", role: .destructive) { calls.send("reject") }
                        Button("Silence") { calls.send("silence") }
                    }
                }
                if !calls.message.isEmpty { Note(text: calls.message, symbol: "exclamationmark.triangle", error: true) }
            }
        }
    }
}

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

struct CallCard: View {
    let calls: Calls
    var body: some View {
        if let state = calls.state {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    IconTile(symbol: state.ringing ? "phone.arrow.down.left.fill" : "phone.fill", fill: AnyShapeStyle(Theme.gradient(0x08704a, 0x178a4c)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.ringing ? "Incoming call" : "On a call").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.mute)
                        Text(state.caller.isEmpty ? "Unknown caller" : state.caller).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                if state.ringing {
                    HStack {
                        Button("Reject", systemImage: "phone.down.fill", role: .destructive) { calls.send("reject") }
                        Button("Silence", systemImage: "bell.slash.fill") { calls.send("silence") }
                    }.buttonStyle(.pill)
                }
                if !calls.message.isEmpty { Note(text: calls.message, symbol: "exclamationmark.triangle", color: Theme.danger) }
            }.card(padding: 14)
        }
    }
}

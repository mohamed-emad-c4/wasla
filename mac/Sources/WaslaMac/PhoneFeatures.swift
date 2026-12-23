import SwiftUI
import UserNotifications
import WaslaCore

@MainActor @Observable final class PhoneFeatures {
    var battery: Int?
    var charging = false
    var ringing = false
    private var alert = LowBatteryAlert()
    init(server: Server) {
        server.onFeatureMessage { [weak self] type, data in
            Task { @MainActor in self?.receive(type, data) }
        }
    }
    private func receive(_ type: String, _ data: Data) {
        if type == "status", let status = try? JSONDecoder().decode(PhoneStatusMessage.self, from: data) {
            battery = status.battery; charging = status.charging
            if alert.update(battery: status.battery, charging: status.charging), Bundle.main.bundleIdentifier != nil {
                let content = UNMutableNotificationContent(); content.title = "Phone battery low"; content.body = "Your phone battery is at \(status.battery)%."; content.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            }
        } else if type == "ring_state", let state = try? JSONDecoder().decode(RingStateMessage.self, from: data) { ringing = state.ringing }
    }
}
extension Model {
    var ringTitle: String { phoneFeatures?.ringing == true ? "Stop Ringing" : "Ring Phone" }
    func toggleRing() { server?.sendFeature(RingCommand(ringing: phoneFeatures?.ringing == true)) }
}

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
/// The phone's battery, and the button that makes it ring.
struct BatteryLabel: View {
    let model: Model
    var short = false
    var body: some View {
        if model.status?.connected == true, let phone = model.phoneFeatures, let battery = phone.battery {
            Label(short ? "\(battery)%" : "Battery: \(battery)% · \(phone.charging ? "Charging" : "Not charging")",
                  systemImage: phone.charging ? "battery.100percent.bolt" : battery > 60 ? "battery.75percent" : battery > 25 ? "battery.50percent" : "battery.25percent")
                .font(.system(size: 12.5)).foregroundStyle(Theme.mute)
                .accessibilityLabel("Battery \(battery) percent, \(phone.charging ? "charging" : "not charging")")
        }
    }
}
extension Model {
    var ringTitle: String { phoneFeatures?.ringing == true ? "Stop ringing" : "Ring phone" }
    func toggleRing() { server?.sendFeature(RingCommand(ringing: phoneFeatures?.ringing == true)) }
}

import SwiftUI
import UserNotifications
import WaslaCore

enum Live: String, CaseIterable, Sendable {
    case camera, microphone
    var name: String { self == .camera ? "camera" : "microphone" }
}

/// The time chosen on a page before turning on, or while on.
enum LiveLength: Hashable {
    case minute, quarter, half, hour, until
    static let choices: [(LiveLength, String)] = [(.minute, "1 min"), (.quarter, "15 min"), (.half, "30 min"), (.hour, "1 hour"), (.until, "Until…")]
    func end(from now: Date, clock: Date) -> Date? {
        switch self {
        case .minute: return now.addingTimeInterval(LiveTimer.start)
        case .quarter: return now.addingTimeInterval(15 * 60)
        case .half: return now.addingTimeInterval(30 * 60)
        case .hour: return now.addingTimeInterval(3600)
        case .until:
            let parts = Calendar.current.dateComponents([.hour, .minute], from: clock)
            return LiveTimer.next(hour: parts.hour ?? 0, minute: parts.minute ?? 0, after: now)
        }
    }
}

/// The question at the end of the time.
enum LiveNotification {
    static let category = "live"
    static var actions: [UNNotificationAction] {
        [("15", "15 more minutes"), ("30", "30 more minutes"), ("60", "1 more hour")].map { UNNotificationAction(identifier: "live:" + $0.0, title: $0.1, options: []) }
            + [UNNotificationAction(identifier: "live:choose", title: "Choose a time…", options: [.foreground]),
               UNNotificationAction(identifier: "live:off", title: "Turn off now", options: [.destructive])]
    }
    private static func identifier(_ live: Live) -> String { "wasla.live." + live.rawValue }
    static func post(_ live: Live) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Phone \(live.name): time is up"
        content.body = "It turns off in \(Int(LiveTimer.grace)) seconds. Open Options to keep it on."
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["live": live.rawValue]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier(live), content: content, trigger: nil))
    }
    static func remove(_ live: Live) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier(live)])
    }
}

/// On the Camera and Microphone pages: the time to stay on, the time left, and the question when it ends.
struct LiveLimitRows: View {
    let mirror: PhoneMirror
    let live: Live
    @State private var clock = Date().addingTimeInterval(3600)
    private var timer: LiveTimer? { mirror.timers[live] }
    var body: some View {
        if let timer {
            let left = LiveTimer.text(timer.left(mirror.now))
            if timer.asking { Note(text: "Time is up. The \(live.name) turns off in \(left).", symbol: "timer", error: true) }
            Row("Turns off at \(timer.end.formatted(date: .omitted, time: .shortened))", "\(left) left. Wasla asks first.") {
                Menu("Add Time") {
                    ForEach(LiveLength.choices.filter { $0.0 != .minute && $0.0 != .until }, id: \.0) { choice in
                        Button(choice.1) { if let end = choice.0.end(from: Date(), clock: clock) { mirror.keep(live, until: end) } }
                    }
                }.fixedSize()
            }
            HStack {
                DatePicker("Or keep it on until", selection: $clock, displayedComponents: .hourAndMinute)
                Button("Set") { if let end = LiveLength.until.end(from: Date(), clock: clock) { mirror.keep(live, until: end) } }
                    .disabled(LiveLength.until.end(from: mirror.now, clock: clock) == nil)
            }
        } else {
            Picker(selection: Binding(get: { mirror.lengths[live] ?? .minute }, set: { mirror.lengths[live] = $0 })) {
                ForEach(LiveLength.choices, id: \.0) { Text($0.1).tag($0.0) }
            } label: { Text("Turn off after"); Text("Wasla asks first, then turns it off if you do not answer.") }
            if mirror.lengths[live] == .until {
                DatePicker("Until", selection: Binding(get: { mirror.clocks[live] ?? clock }, set: { mirror.clocks[live] = $0 }), displayedComponents: .hourAndMinute)
                if LiveLength.until.end(from: Date(), clock: mirror.clocks[live] ?? clock) == nil {
                    Note(text: "Pick a time within the next 12 hours.", symbol: "clock", error: true)
                }
            }
        }
    }
}

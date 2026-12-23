import Foundation

/// How long the camera or the microphone stays on. When the time is up it asks, and turns off
/// if nobody answers, so neither is ever left running all day.
public struct LiveTimer: Equatable, Sendable {
    public static let start: TimeInterval = 60
    /// The time to answer, so a call is not cut the moment the time ends.
    public static let grace: TimeInterval = 30
    public static let longest: TimeInterval = 12 * 3600

    public private(set) var end: Date
    public private(set) var asking = false

    public init(end: Date) { self.end = end }

    public enum Event: Equatable, Sendable { case none, ask, off }

    /// Call about once a second. After the Mac sleeps past the end, the full time to answer still follows.
    public mutating func check(_ now: Date) -> Event {
        guard now >= end else { return .none }
        if asking { return .off }
        asking = true; end = now.addingTimeInterval(Self.grace)
        return .ask
    }
    /// Until the end, or while asking, until it turns off.
    public func left(_ now: Date) -> TimeInterval { max(0, end.timeIntervalSince(now)) }

    /// The next time the clock shows this hour and minute, if it is near enough.
    public static func next(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        guard let date = calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .nextTime),
              date.timeIntervalSince(now) <= longest else { return nil }
        return date
    }
    /// "0:45", "12:05", "1:30:00".
    public static func text(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

import Foundation

/// Call log (F33), contacts (F34), scheduled messages (F35) and quick replies (F36).
public struct CallEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: Int64
    public let number, name, type: String
    public let time, duration: Int64
    public var title: String { !name.isEmpty ? name : number.isEmpty ? "Unknown number" : number }
    public var missed: Bool { type == "missed" }
}
public struct CallsWire: Codable, Sendable {
    public let req: String
    public let items: [CallEntry]?
    public let more: Bool?
    public let reason: String?
}
public struct ContactNumber: Codable, Sendable, Equatable {
    public let number, label: String
}
public struct Contact: Codable, Sendable, Equatable, Identifiable {
    public let id: Int64
    public let name: String
    public let numbers: [ContactNumber]
}
public struct ContactsWire: Codable, Sendable {
    public let req: String
    public let items: [Contact]?
    public let more: Bool?
    public let reason: String?
}
public struct DialResultWire: Codable, Sendable {
    public let req: String
    public let ok: Bool
    public let reason: String?
}
/// A message waiting on the phone for its time. The phone keeps the list and does the sending.
public struct ScheduledSms: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let to, name, text: String
    public let at: Int64
    /// pending, sending, sent, failed or missed.
    public let state: String
    public let reason: String?
}
public struct ScheduledWire: Codable, Sendable {
    public let items: [ScheduledSms]?
    public let more: Bool?
    /// Why the request that carried `req` was refused.
    public let error: String?
    public let req: String?
}
/// The list arrives in as many frames as it needs.
public struct ScheduledList: Sendable {
    public private(set) var items: [ScheduledSms] = []
    private var building: [ScheduledSms] = []
    public init() {}
    public mutating func receive(_ wire: ScheduledWire) {
        guard let part = wire.items else { return }
        building += part
        if wire.more != true { items = building; building = [] }
    }
    public mutating func disconnected() { building = [] }
}
public struct PhoneRequest: Codable, Sendable {
    public var type: String
    public var req: String
    public var id, query, number, to, name, text: String?
    public var before, at: Int64?
    public init(_ type: String, req: String = UUID().uuidString.lowercased(), id: String? = nil, query: String? = nil, number: String? = nil, to: String? = nil, name: String? = nil, text: String? = nil, before: Int64? = nil, at: Int64? = nil) {
        self.type = type; self.req = req; self.id = id; self.query = query; self.number = number; self.to = to; self.name = name; self.text = text; self.before = before; self.at = at
    }
}
public enum Dial {
    /// Plain numbers only: codes with * or # can change settings on the line.
    public static func number(_ raw: String) -> String? {
        let value = raw.filter { !" -().\u{00a0}\u{200e}\u{200f}".contains($0) }
        return value.wholeMatch(of: /\+?[0-9]{2,20}/) == nil ? nil : value
    }
}
/// Ready-made answers, kept on the Mac.
public enum QuickReplies {
    public static let defaults = ["On my way.", "I'll call you back.", "I can't talk now.", "OK, thank you."]
    public static func clean(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return Array(list.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(20))
    }
}

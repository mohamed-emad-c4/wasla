import Foundation

public struct SmsThread: Codable, Sendable, Equatable, Identifiable {
    public let thread: Int64
    public let address, name, snippet: String
    public let time: Int64
    public let unread: Int
    public var id: Int64 { thread }
    public var title: String { name.isEmpty ? address : name }
}
public struct SmsMessage: Codable, Sendable, Equatable, Identifiable {
    public let id: Int64
    public let body: String
    public let time: Int64
    public let out: Bool
}
public struct SmsThreadsWire: Codable, Sendable {
    public let req: String
    public let items: [SmsThread]?
    public let more: Bool?
    public let reason: String?
}
public struct SmsMessagesWire: Codable, Sendable {
    public let req: String
    public let items: [SmsMessage]?
    public let more: Bool?
    public let reason: String?
}
public struct SmsResultWire: Codable, Sendable {
    public let req: String
    public let ok: Bool
    public let reason: String?
}
public struct SmsRequest: Codable, Sendable {
    public var type: String
    public var req: String
    public var thread: Int64?
    public var before: Int64?
    public var to: String?
    public var text: String?
    public init(type: String, req: String = UUID().uuidString.lowercased(), thread: Int64? = nil, before: Int64? = nil, to: String? = nil, text: String? = nil) {
        self.type = type; self.req = req; self.thread = thread; self.before = before; self.to = to; self.text = text
    }
}
public enum SmsText {
    public static let limit = 1600
    public static func canSend(to: String, text: String) -> Bool {
        let number = to.filter { !" -().".contains($0) }
        return number.wholeMatch(of: /\+?[0-9*#]{2,20}/) != nil && !text.isEmpty && text.utf16.count <= limit
    }
}

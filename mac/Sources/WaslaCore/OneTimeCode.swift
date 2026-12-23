import Foundation

/// A verification code the phone found. Only digits are accepted: it goes straight to the clipboard.
public struct OneTimeCode: Decodable, Sendable, Equatable {
    public let code, from: String
    public var valid: Bool { (4...8).contains(code.utf8.count) && code.utf8.allSatisfy { (48...57).contains($0) } }
    public init(code: String, from: String) { self.code = code; self.from = from }
}

/// The same code arrives twice when an SMS app and its notification both carry it.
public struct CodeFilter: Sendable {
    private var last: (code: String, at: Date)?
    public init() {}
    public mutating func accept(_ code: OneTimeCode, now: Date = Date()) -> Bool {
        guard code.valid else { return false }
        if let last, last.code == code.code, now.timeIntervalSince(last.at) < 600 { return false }
        last = (code.code, now)
        return true
    }
}

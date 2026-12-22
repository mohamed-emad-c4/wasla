import Foundation

public struct CallStateWire: Codable, Sendable, Equatable {
    public var type = "call_state"
    public var ringing: Bool, active: Bool
    public var caller: String
    public init(ringing: Bool, active: Bool, caller: String) { self.ringing = ringing; self.active = active; self.caller = caller }
}
public struct CallResultWire: Codable, Sendable, Equatable {
    public var type = "call_result"
    public var action: String
    public var ok: Bool
}

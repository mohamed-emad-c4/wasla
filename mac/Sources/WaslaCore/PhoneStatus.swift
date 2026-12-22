import Foundation

public struct PhoneStatusMessage: Decodable, Sendable {
    public let battery: Int
    public let charging: Bool
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        battery = try c.decode(Int.self, forKey: .battery)
        charging = try c.decode(Bool.self, forKey: .charging)
        guard (0...100).contains(battery) else { throw DecodingError.dataCorruptedError(forKey: .battery, in: c, debugDescription: "Invalid battery") }
    }
    enum CodingKeys: String, CodingKey { case battery, charging }
}
public struct RingStateMessage: Decodable, Sendable { public let ringing: Bool }
public struct RingCommand: Encodable, Sendable { public let type: String; public init(ringing: Bool) { type = ringing ? "ring_stop" : "ring_start" } }
public struct LowBatteryAlert {
    private var alerted = false
    public init() {}
    public mutating func update(battery: Int, charging: Bool) -> Bool {
        if charging || battery > 15 { alerted = false; return false }
        if alerted { return false }; alerted = true; return true
    }
}

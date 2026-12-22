import Foundation

public struct MediaStateWire: Codable, Sendable, Equatable {
    public var type = "media_state"
    public var available: Bool, playing: Bool
    public var title: String, artist: String, app: String
}
public struct ActionWire: Codable, Sendable, Equatable {
    public var type: String
    public var action: String
    public init(type: String, action: String) { self.type = type; self.action = action }
}

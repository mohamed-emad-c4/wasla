import Foundation

public struct ClipboardWire: Codable, Sendable, Equatable {
    public var type = "clip_set"
    public var text: String
    /// nil when the text cannot be sent: empty, too long, or too big for one frame once encoded.
    public init?(_ text: String) {
        guard !text.isEmpty, text.utf16.count <= 16_000 else { return nil }
        self.text = text
        guard let data = try? JSONEncoder().encode(self), data.count <= 65_536 else { return nil }
    }
}

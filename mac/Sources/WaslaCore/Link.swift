import Foundation

/// A web link passed between the two devices. Only http and https are ever opened.
public struct LinkWire: Codable, Sendable, Equatable {
    public var type = "link_open"
    public var url: String
    public init?(_ text: String) {
        url = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.webURL(url) != nil else { return nil }
    }
    public static func webURL(_ text: String) -> URL? {
        guard text.utf16.count <= 8000, !text.contains(where: \.isWhitespace), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else { return nil }
        return url
    }
}

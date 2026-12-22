import Foundation

public struct PhotoItem: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var path: String
    public var size: Int64, time: Int64
}
public struct PhotoListWire: Codable, Sendable {
    public var type = "photos"
    public var req: String
    public var items: [PhotoItem]?
    public var reason: String?
}
public struct PhotoThumbWire: Codable, Sendable {
    public var type = "photo_thumbnail"
    public var req: String
    public var id: Int64
    public var data: String
}
public struct PhotoRequest: Codable, Sendable, Equatable {
    public var type: String
    public var req: String
    public var limit: Int?
    public var id: Int64?
    public init(type: String, req: String, limit: Int? = nil, id: Int64? = nil) { self.type = type; self.req = req; self.limit = limit; self.id = id }
}

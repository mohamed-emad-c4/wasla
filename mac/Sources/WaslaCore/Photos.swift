import Foundation

public struct PhotoItem: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var path: String
    public var size: Int64, time: Int64
    public init(id: Int64, path: String, size: Int64, time: Int64) { self.id = id; self.path = path; self.size = size; self.time = time }
}
public struct PhotoListWire: Codable, Sendable {
    public var type = "photos"
    public var req: String
    public var items: [PhotoItem]?
    public var more: Bool?
    public var reason: String?
    public init(req: String, items: [PhotoItem]?, more: Bool? = nil) { self.req = req; self.items = items; self.more = more }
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
    public var before: Int64?, beforeId: Int64?
    public init(type: String, req: String, limit: Int? = nil, id: Int64? = nil, before: Int64? = nil, beforeId: Int64? = nil) {
        self.type = type; self.req = req; self.limit = limit; self.id = id; self.before = before; self.beforeId = beforeId
    }
}

/// The library as far as it has been loaded, one page at a time.
public struct PhotoPages: Sendable {
    public static let size = 60
    public private(set) var items: [PhotoItem] = []
    public private(set) var more = false
    public private(set) var loading = false
    public private(set) var request = ""
    private var known = Set<Int64>()
    public init() {}
    /// Starts over from the newest photo.
    public mutating func restart(_ request: String) -> PhotoRequest {
        self = PhotoPages(); self.request = request; loading = true
        return PhotoRequest(type: "photos_list", req: request, limit: Self.size)
    }
    /// The next older page, or nil when there is none or one is already on the way.
    public mutating func next() -> PhotoRequest? {
        guard more, !loading, let last = items.last else { return nil }
        loading = true
        return PhotoRequest(type: "photos_list", req: request, limit: Self.size, before: last.time, beforeId: last.id)
    }
    /// False when the reply belongs to an older listing.
    public mutating func receive(_ list: PhotoListWire) -> Bool {
        guard list.req == request, loading else { return false }
        loading = false
        let fresh = (list.items ?? []).filter { known.insert($0.id).inserted }
        items += fresh
        // A page with nothing new would ask for itself for ever.
        more = list.more == true && !fresh.isEmpty
        return true
    }
    /// A page that never arrived may be asked for again.
    public mutating func giveUp() { loading = false }
}

/// Keeps only a few thumbnails in flight, and serves what was scrolled to last first.
public struct ThumbQueue: Sendable {
    private var waiting: [Int64] = []
    private var sent = Set<Int64>()
    private let limit: Int
    public init(limit: Int = 8) { self.limit = limit }
    /// Returns the ids to request now.
    public mutating func want(_ id: Int64) -> [Int64] {
        guard !sent.contains(id) else { return [] }
        waiting.removeAll { $0 == id }; waiting.append(id)
        return fill()
    }
    public mutating func received(_ id: Int64) -> [Int64] { sent.remove(id); return fill() }
    private mutating func fill() -> [Int64] {
        var next: [Int64] = []
        while sent.count < limit, let id = waiting.popLast() { sent.insert(id); next.append(id) }
        return next
    }
}

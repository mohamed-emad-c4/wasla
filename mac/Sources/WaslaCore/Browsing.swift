import Foundation

public enum BrowseError: String, Error, Sendable, CaseIterable {
    case not_allowed, disabled, not_found, invalid_path, too_many, io, notConnected, timeout
}
public struct RemoteEntry: Sendable, Equatable, Codable {
    public let name: String
    public let isDirectory: Bool
    public let size: Int64
    public let modified: Date
}
public struct FileListing: Sendable, Equatable, Codable {
    public let path: String
    public let entries: [RemoteEntry]
    public let truncated: Bool
    /// Bytes on the phone's storage, when the phone says.
    public var free: Int64? = nil
    public var total: Int64? = nil
}
struct BrowseWire: Codable {
    var type: String
    var req = UUID().uuidString.lowercased()
    var path: String?
    var paths: [String]?
    var entries: [Entry]?
    var more: Bool?
    var truncated: Bool?
    var count: Int?
    var reason: String?
    var free: Int64?
    var total: Int64?
    /// Convert photos before sending them: "jpeg" or "small".
    var photo: String?
    struct Entry: Codable { let name: String; let dir: Bool; let size: Int64; let time: Double }
}
final class BrowseGroup {
    var remaining: Int
    var count = 0
    var finished = false
    let completion: @Sendable (Result<Int, BrowseError>) -> Void
    init(_ remaining: Int, _ completion: @escaping @Sendable (Result<Int, BrowseError>) -> Void) { self.remaining = remaining; self.completion = completion }
    func finish(_ result: Result<Int, BrowseError>) {
        guard !finished else { return }
        switch result {
        case .failure(let error): finished = true; completion(.failure(error))
        case .success(let n):
            let sum = count.addingReportingOverflow(n)
            guard !sum.overflow else { finished = true; completion(.failure(.io)); return }
            count = sum.partialValue; remaining -= 1; if remaining == 0 { finished = true; completion(.success(count)) }
        }
    }
}
struct BrowseState {
    struct Pending {
        var deadline: Date
        var path: String?
        var entries: [RemoteEntry] = []
        var truncated = false
        var listing: (@Sendable (Result<FileListing, BrowseError>) -> Void)?
        var group: BrowseGroup?
    }
    private var pending: [String: Pending] = [:]
    static func valid(_ path: String) -> Bool {
        path.utf8.count <= 4096 && !path.contains("\0") && (path.isEmpty || path.components(separatedBy: "/").allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." })
    }
    mutating func list(_ path: String, completion: @escaping @Sendable (Result<FileListing, BrowseError>) -> Void) -> BrowseWire? {
        guard Self.valid(path) else { completion(.failure(.invalid_path)); return nil }
        let wire = BrowseWire(type: "fs_list", path: path)
        pending[wire.req] = Pending(deadline: Date().addingTimeInterval(20), path: path, listing: completion)
        return wire
    }
    mutating func download(_ paths: [String], photo: PhotoSize = .original, completion: @escaping @Sendable (Result<Int, BrowseError>) -> Void) -> [BrowseWire] {
        guard !paths.isEmpty, paths.allSatisfy(Self.valid) else { completion(.failure(.invalid_path)); return [] }
        let size = photo == .original ? nil : photo.rawValue
        var frames: [BrowseWire] = []; var wire = BrowseWire(type: "fs_get", paths: [], photo: size)
        for path in paths {
            var next = wire; next.paths!.append(path)
            if (try? JSONEncoder().encode(next).count) ?? Int.max > 65536 {
                frames.append(wire); wire = BrowseWire(type: "fs_get", paths: [path], photo: size)
            } else { wire = next }
        }
        frames.append(wire)
        let group = BrowseGroup(frames.count, completion)
        for frame in frames { pending[frame.req] = Pending(deadline: Date().addingTimeInterval(20), group: group) }
        return frames
    }
    mutating func receive(_ wire: BrowseWire) {
        guard var item = pending[wire.req] else { return }
        if wire.type == "fs_error" { fail(wire.req, BrowseError(rawValue: wire.reason ?? "") ?? .io); return }
        if wire.type == "fs_queued", let group = item.group, let count = wire.count, count >= 0 {
            pending[wire.req] = nil; group.finish(.success(count)); return
        }
        guard wire.type == "fs_entries", let callback = item.listing, let entries = wire.entries, let more = wire.more else { return }
        for e in entries where !e.name.isEmpty && e.name != "." && e.name != ".." && !e.name.contains("/") && !e.name.contains("\0") {
            if item.entries.count == 5000 { item.truncated = true; continue }
            guard e.time.isFinite else { continue }
            item.entries.append(RemoteEntry(name: e.name, isDirectory: e.dir, size: e.size, modified: Date(timeIntervalSince1970: e.time / 1000)))
        }
        item.truncated = item.truncated || wire.truncated == true
        if more { pending[wire.req] = item }
        else { pending[wire.req] = nil; callback(.success(FileListing(path: item.path!, entries: item.entries, truncated: item.truncated, free: wire.free, total: wire.total))) }
    }
    private mutating func fail(_ req: String, _ error: BrowseError) {
        guard let item = pending.removeValue(forKey: req) else { return }
        item.listing?(.failure(error)); item.group?.finish(.failure(error))
    }
    mutating func tick(_ now: Date) { for key in Array(pending.keys) where pending[key]!.deadline <= now { fail(key, .timeout) } }
    mutating func disconnect() { for key in Array(pending.keys) { fail(key, .notConnected) } }
}

import Foundation
import Network

/// `reason` is the protocol's: not_allowed, disabled, not_found, exists, no_space, invalid_path, io, ...
public struct DiskError: Error, Equatable, Sendable {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
}
/// The bytes of one read, as they arrive.
public protocol DiskStream: Sendable {
    var length: Int64 { get }
    /// nil after the last byte.
    func next() async throws -> Data?
    func close()
}
/// The phone's storage as the Finder volume needs it. Paths are as in file browsing; "" is the root.
public protocol DiskBackend: Sendable {
    func list(_ path: String) async throws -> FileListing
    func read(_ path: String, offset: Int64, length: Int64) async throws -> any DiskStream
    func write(_ path: String, from file: URL, size: Int64) async throws
    func makeFolder(_ path: String) async throws
    func delete(_ path: String) async throws
    func move(_ path: String, to: String) async throws
}
struct DiskWire: Codable, Sendable {
    var type: String
    var req: String
    var path: String?
    var to: String?
    var offset: Int64?
    var length: Int64?
    var size: Int64?
    var reason: String?
    /// For `fs_replace`: the new content's hash, the hash it was edited from, and where it ended up.
    var sha256: String?
    var base: String?
    var conflict: Bool?
}
/// What a disk request ends with: `fs_ok` on the control connection, or a data connection the phone opened.
enum DiskAnswer: @unchecked Sendable {
    case done
    case data(DiskChannel, length: Int64)
}
struct DiskChannel: @unchecked Sendable {
    let connection: NWConnection
    let close: @Sendable () -> Void

    func receive(_ maximum: Int, minimum: Int = 1, within seconds: Double = 30) async throws -> Data {
        let timeout = DispatchWorkItem { close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timeout)
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: minimum, maximumLength: maximum) { data, _, _, error in
                if let data, data.count >= minimum, error == nil { done.resume(returning: data) }
                else { done.resume(throwing: DiskError("io")) }
            }
        }
    }
    func send(_ data: Data) async throws {
        let timeout = DispatchWorkItem { close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if error == nil { done.resume() } else { done.resume(throwing: DiskError("io")) }
            })
        }
    }
}
final class DiskRead: DiskStream, @unchecked Sendable {
    let length: Int64
    private var left: Int64
    private let channel: DiskChannel
    init(_ channel: DiskChannel, length: Int64) { self.channel = channel; self.length = length; left = length }
    func next() async throws -> Data? {
        guard left > 0 else { return nil }
        let data = try await channel.receive(Int(min(left, 262_144)))
        left -= Int64(data.count)
        return data
    }
    func close() { channel.close() }
}
/// At most `limit` transfers at once; the rest wait their turn.
actor DiskGate {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init(_ limit: Int) { free = limit }
    func enter() async { if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } } }
    func leave() { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
}

extension Server: DiskBackend {
    public func list(_ path: String) async throws -> FileListing {
        try await withCheckedThrowingContinuation { done in
            listFiles(path: path) { result in
                switch result {
                case .success(let listing): done.resume(returning: listing)
                case .failure(let error): done.resume(throwing: DiskError(error.rawValue))
                }
            }
        }
    }
    public func read(_ path: String, offset: Int64, length: Int64) async throws -> any DiskStream {
        await diskGate.enter()
        do {
            guard case let .data(channel, count) = try await disk(DiskWire(type: "fs_read", req: "", path: path, offset: offset, length: length))
            else { throw DiskError("io") }
            return GatedRead(stream: DiskRead(channel, length: count), gate: diskGate)
        } catch { await diskGate.leave(); throw error }
    }
    public func write(_ path: String, from file: URL, size: Int64) async throws {
        await diskGate.enter()
        do { try await upload(path, from: file, size: size); await diskGate.leave() }
        catch { await diskGate.leave(); throw error }
    }
    private func upload(_ path: String, from file: URL, size: Int64) async throws {
        _ = try await push(DiskWire(type: "fs_write", req: "", path: path, size: size), from: file, size: size)
    }
    /// Sends a request that the phone answers by taking `size` bytes, and returns its verdict.
    private func push(_ request: DiskWire, from file: URL, size: Int64) async throws -> DiskWire {
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        guard case let .data(channel, _) = try await disk(request) else { throw DiskError("io") }
        defer { channel.close() }
        var left = size
        while left > 0 {
            guard let chunk = try source.read(upToCount: Int(min(left, 262_144))), !chunk.isEmpty else { throw DiskError("io") }
            try await channel.send(chunk); left -= Int64(chunk.count)
        }
        // The phone checks the whole file before it answers, which takes a while for a large one.
        let header = try await channel.receive(4, minimum: 4, within: 180)
        let count = try Framing.length(header)
        let answer = try JSONDecoder().decode(DiskWire.self, from: try await channel.receive(count, minimum: count))
        guard answer.type == "fs_ok" else { throw DiskError(answer.reason ?? "io") }
        return answer
    }
    public func replace(_ path: String, from file: URL, size: Int64, sha256: String, base: String) async throws -> (path: String, conflict: Bool) {
        await diskGate.enter()
        do {
            let answer = try await push(DiskWire(type: "fs_replace", req: "", path: path, size: size, sha256: sha256, base: base), from: file, size: size)
            await diskGate.leave()
            return (answer.path ?? path, answer.conflict == true)
        } catch { await diskGate.leave(); throw error }
    }
    public func makeFolder(_ path: String) async throws { _ = try await disk(DiskWire(type: "fs_mkdir", req: "", path: path)) }
    public func delete(_ path: String) async throws { _ = try await disk(DiskWire(type: "fs_delete", req: "", path: path)) }
    public func move(_ path: String, to: String) async throws { _ = try await disk(DiskWire(type: "fs_move", req: "", path: path, to: to)) }
}
private final class GatedRead: DiskStream, @unchecked Sendable {
    private let stream: DiskRead
    private let gate: DiskGate
    private let lock = NSLock()
    private var closed = false
    var length: Int64 { stream.length }
    init(stream: DiskRead, gate: DiskGate) { self.stream = stream; self.gate = gate }
    func next() async throws -> Data? { try await stream.next() }
    func close() {
        let first = lock.withLock { defer { closed = true }; return !closed }
        if first { stream.close(); Task { await gate.leave() } }
    }
    deinit { close() }
}

import Foundation
import CryptoKit

/// What editing a phone file in place needs from the phone.
public protocol EditBackend: Sendable {
    func read(_ path: String, offset: Int64, length: Int64) async throws -> any DiskStream
    /// Writes beside the target, verifies, and only then replaces it. If the file no longer has the content
    /// `base`, both are kept and `conflict` is true, with the path of the new copy.
    func replace(_ path: String, from file: URL, size: Int64, sha256: String, base: String) async throws -> (path: String, conflict: Bool)
}
extension Server: EditBackend {}

/// One phone file being edited. The working copy stays on the Mac until the user closes it.
public struct PhoneEdit: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var path: String
    public let name: String
    /// The content the phone had when this copy was taken or last saved.
    public var base: String
    public let peer: String
}

public enum SaveOutcome: Sendable, Equatable {
    case unchanged
    case saved
    /// The phone's file had changed: it was left alone and this copy was saved next to it.
    case conflict(path: String)
}

/// Working copies live in their own folders and survive a lost connection and a restart (F40).
public actor EditStore {
    public static let limit: Int64 = 500 * 1024 * 1024
    private let folder: URL
    private var saving = Set<String>()
    public init(directory: URL = Identity.defaultDirectory) {
        folder = directory.appendingPathComponent("edits", isDirectory: true)
    }
    private func own(_ id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }
    public nonisolated func file(_ edit: PhoneEdit) -> URL {
        folder.appendingPathComponent(edit.id, isDirectory: true).appendingPathComponent(FileNames.sanitize(edit.name))
    }
    private func write(_ edit: PhoneEdit) throws {
        try JSONEncoder().encode(edit).write(to: own(edit.id).appendingPathComponent(".meta.json"), options: .atomic)
    }
    public func list() -> [PhoneEdit] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { try? JSONDecoder().decode(PhoneEdit.self, from: Data(contentsOf: $0.appendingPathComponent(".meta.json"))) }
            .sorted { $0.path < $1.path }
    }
    static func hash(_ url: URL) throws -> (size: Int64, sha256: String) {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var hash = SHA256(); var count: Int64 = 0
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: 262_144), !data.isEmpty else { return false }
            hash.update(data: data); count += Int64(data.count); return true
        }) {}
        return (count, hash.finalize().map { String(format: "%02x", $0) }.joined())
    }
    /// Copies the phone file here. Nothing is kept or replaced unless all of it arrived.
    public func open(_ path: String, peer: String, from backend: any EditBackend) async throws -> PhoneEdit {
        let existing = list().first { $0.path == path && $0.peer == peer }
        // Unsaved work wins over a fresh copy.
        if let existing, changed(existing) { return existing }
        // A clean copy is fetched again into the same file, which another app may still have open.
        let edit = existing ?? PhoneEdit(id: UUID().uuidString.lowercased(), path: path, name: (path as NSString).lastPathComponent, base: "", peer: peer)
        try FileManager.default.createDirectory(at: own(edit.id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let incoming = own(edit.id).appendingPathComponent(".incoming")
        defer { try? FileManager.default.removeItem(at: incoming) }
        do {
            let stream = try await backend.read(path, offset: 0, length: Self.limit + 1)
            defer { stream.close() }
            guard stream.length <= Self.limit else { throw DiskError("too_large") }
            try? FileManager.default.removeItem(at: incoming)
            guard FileManager.default.createFile(atPath: incoming.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw DiskError("io") }
            let handle = try FileHandle(forWritingTo: incoming); defer { try? handle.close() }
            var received: Int64 = 0
            while let data = try await stream.next() { try handle.write(contentsOf: data); received += Int64(data.count) }
            guard received == stream.length else { throw DiskError("io") }
            try handle.synchronize()
            // The other app may have saved while the bytes were on their way.
            if existing != nil && changed(edit) { return edit }
            var done = edit; done.base = try Self.hash(incoming).sha256
            guard rename(incoming.path, file(edit).path) == 0 else { throw DiskError("io") }
            try write(done)
            return done
        } catch {
            if existing == nil { try? FileManager.default.removeItem(at: own(edit.id)) }
            throw error
        }
    }
    /// True when the working copy differs from what the phone was last known to have.
    public func changed(_ edit: PhoneEdit) -> Bool {
        (try? Self.hash(file(edit)).sha256).map { $0 != edit.base } ?? false
    }
    public func current(_ id: String) -> PhoneEdit? { list().first { $0.id == id } }
    public func save(_ id: String, to backend: any EditBackend) async throws -> SaveOutcome {
        guard var edit = current(id) else { throw DiskError("not_found") }
        guard !saving.contains(id) else { throw DiskError("busy") }
        saving.insert(id); defer { saving.remove(id) }
        // Send a snapshot: the editor may write again while the bytes are on their way.
        let snapshot = own(id).appendingPathComponent(".sending")
        try? FileManager.default.removeItem(at: snapshot)
        try FileManager.default.copyItem(at: file(edit), to: snapshot)
        defer { try? FileManager.default.removeItem(at: snapshot) }
        let (size, sha) = try Self.hash(snapshot)
        if sha == edit.base { return .unchanged }
        let result = try await backend.replace(edit.path, from: snapshot, size: size, sha256: sha, base: edit.base)
        edit.base = sha; edit.path = result.path
        try write(edit)
        return result.conflict ? .conflict(path: result.path) : .saved
    }
    /// Closes an edit. The working copy goes to the Mac's Trash, so unsaved text can still be got back.
    public func close(_ id: String) {
        guard let edit = current(id) else { return }
        if changed(edit) { try? FileManager.default.trashItem(at: own(id), resultingItemURL: nil) }
        else { try? FileManager.default.removeItem(at: own(id)) }
    }
}

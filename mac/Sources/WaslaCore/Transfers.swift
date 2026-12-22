import Foundation
import Network
import CryptoKit
import Darwin

public enum TransferDirection: String, Codable, Sendable { case incoming, outgoing }
public enum TransferState: Equatable, Sendable {
    case queued, active, done, failed(reason: String), cancelled
}
public struct Transfer: Identifiable, Sendable, Equatable {
    public let id: String
    public var name: String
    public let direction: TransferDirection
    public var total: Int64
    public var done: Int64
    public var state: TransferState
    public var finalPath: URL?
}

/// One finished transfer, kept after the list is cleared and the app is closed (F38).
public struct TransferRecord: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let direction: TransferDirection
    public let size: Int64
    public let date: Date
    /// done, failed or cancelled.
    public let outcome: String
    public let reason: String?
    public let path: String?
}

public enum FileNames {
    public static func sanitize(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/").last ?? ""
        s = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != ":" })
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.first == "." {
            s.removeFirst(); s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.isEmpty { return "file" }
        let ext = (s as NSString).pathExtension
        let suffix = ext.isEmpty ? "" : "." + ext
        func prefix(_ text: String, bytes: Int) -> String {
            var result = ""
            for c in text { if result.utf8.count + String(c).utf8.count > bytes { break }; result.append(c) }
            return result
        }
        if s.utf8.count > 200 {
            let tail = prefix(suffix, bytes: 199)
            s = prefix(String(s.dropLast(suffix.count)), bytes: 200 - tail.utf8.count) + tail
        }
        return s
    }
}

// All transfer state and disk work belongs to this queue, never the heartbeat queue.
final class FileTransfers: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.wasla.files", qos: .utility)
    private let lock = NSLock()
    private var snapshot: [Transfer] = []
    var transfers: [Transfer] { lock.withLock { snapshot } }
    private let directory: URL
    private let downloads: URL
    private let update: @Sendable ([Transfer]) -> Void
    private let control: @Sendable (Message) -> Void
    private var connected = false
    private var entries: [Transfer] = []
    private var folders: [String: String] = [:]
    private var sources: [String: URL] = [:]
    private var offers: [String: Message] = [:]
    private var sessions: [String: Session] = [:]
    private var receipts: [String: Receipt] = [:]
    private var lastPublish = Date.distantPast
    private var pendingPublish = false
    private var lastCleanup = Date()
    private let chunk = 64 * 1024
    private var history: [TransferRecord] = []
    private let historyFile: URL
    private var historyHandler: (@Sendable ([TransferRecord]) -> Void)?
    /// Converted photo copies, each in its own folder, deleted once their transfer is over.
    let converted: URL
    private var temporary: [String: URL] = [:]
    private struct Queued: Codable { let id, path, name: String; let dir: String?; let size: Int64?; let sha256: String? }
    private struct Changed: Error {}
    private struct Stamp: Equatable {
        let device: Int32, inode: UInt64, size: Int64, seconds: Int, nanos: Int
        init(_ file: FileHandle) throws {
            var info = stat()
            guard fstat(file.fileDescriptor, &info) == 0 else { throw WireError.invalid }
            device = info.st_dev; inode = info.st_ino; size = info.st_size
            seconds = info.st_mtimespec.tv_sec; nanos = info.st_mtimespec.tv_nsec
        }
    }
    private struct Receipt: Codable { let offer: Message; let path: URL }
    private final class Session: @unchecked Sendable {
        let connection: NWConnection
        let close: @Sendable () -> Void
        var file: FileHandle?
        var done: Int64 = 0
        var touched = Date()
        var stamp: Stamp?
        init(_ c: NWConnection, close: @escaping @Sendable () -> Void) { connection = c; self.close = close }
        deinit { try? file?.close() }
    }
    init(directory: URL, downloads: URL, update: @escaping @Sendable ([Transfer]) -> Void, control: @escaping @Sendable (Message) -> Void) throws {
        self.directory = directory.appendingPathComponent("transfers", isDirectory: true)
        self.downloads = downloads; self.update = update; self.control = control
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let data = try? Data(contentsOf: self.directory.appendingPathComponent("receipts.json")), let saved = try? JSONDecoder().decode([String: Receipt].self, from: data) { receipts = saved }
        historyFile = directory.appendingPathComponent("history.json")
        if let data = try? Data(contentsOf: historyFile), let saved = try? JSONDecoder().decode([TransferRecord].self, from: data) { history = saved }
        converted = directory.appendingPathComponent("converted", isDirectory: true)
        restoreQueue()
        try cleanup()
        queue.async { if !self.entries.isEmpty { self.publish() } }
    }
    /// What was still waiting to go to the phone when the app last closed (F37).
    private func restoreQueue() {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("queue.json")), let saved = try? JSONDecoder().decode([Queued].self, from: data) else { return }
        for item in saved where validID(item.id) {
            let url = URL(fileURLWithPath: item.path)
            entries.append(Transfer(id: item.id, name: item.name, direction: .outgoing, total: item.size ?? 0, done: 0, state: .queued))
            sources[item.id] = url; folders[item.id] = item.dir; rememberTemporary(item.id, url)
            if let size = item.size, let sha = item.sha256 { offers[item.id] = Message("file_offer", name: item.name, id: item.id, size: size, sha256: sha, dir: item.dir) }
        }
    }
    private func saveQueue() {
        let waiting = entries.filter { $0.direction == .outgoing && ($0.state == .queued || $0.state == .active) }.compactMap { item in
            sources[item.id].map { Queued(id: item.id, path: $0.path, name: item.name, dir: folders[item.id], size: offers[item.id]?.size, sha256: offers[item.id]?.sha256) }
        }
        let url = directory.appendingPathComponent("queue.json")
        if waiting.isEmpty { try? FileManager.default.removeItem(at: url); return }
        guard let data = try? JSONEncoder().encode(waiting), (try? data.write(to: url, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func rememberTemporary(_ id: String, _ url: URL) {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        if folder.deletingLastPathComponent().path == converted.standardizedFileURL.path { temporary[id] = folder }
    }
    private func record(_ item: Transfer) {
        let outcome: String; var reason: String?
        switch item.state {
        case .done: outcome = "done"
        case .cancelled: outcome = "cancelled"
        case .failed(let why): outcome = "failed"; reason = why
        default: return
        }
        history.removeAll { $0.id == item.id }
        history.insert(TransferRecord(id: item.id, name: item.name, direction: item.direction, size: item.total, date: Date(), outcome: outcome, reason: reason, path: item.finalPath?.path), at: 0)
        if history.count > 1000 { history.removeLast(history.count - 1000) }
        saveHistory()
    }
    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history), (try? data.write(to: historyFile, options: .atomic)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyFile.path)
        }
        historyHandler?(history)
    }
    func onHistory(_ handler: @escaping @Sendable ([TransferRecord]) -> Void) { queue.async { self.historyHandler = handler; handler(self.history) } }
    func clearHistory() { queue.async { self.history = []; self.saveHistory() } }
    private func cleanup() throws {
        lastCleanup = Date()
        // Stale partials and their manifests are private and safe to remove together.
        for url in try FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: [.contentModificationDateKey]) where url.pathExtension == "part" {
            let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
            if sessions[url.deletingPathExtension().lastPathComponent] == nil && Date().timeIntervalSince(date) > 7 * 86400 { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json")) }
        }
    }
    private func index(_ id: String) -> Int? { entries.firstIndex { $0.id == id } }
    private func publish(force: Bool = true) {
        if !force && Date().timeIntervalSince(lastPublish) < 0.1 {
            if !pendingPublish { pendingPublish = true; queue.asyncAfter(deadline: .now() + 0.1) { self.pendingPublish = false; self.publish() } }
            return
        }
        lastPublish = Date(); let value = entries
        lock.withLock { snapshot = value }; update(value)
    }
    private func state(_ id: String, _ value: TransferState) {
        if let i = index(id) {
            entries[i].state = value; record(entries[i])
            if [.done, .cancelled].contains(value) || { if case .failed = value { true } else { false } }(), let folder = temporary.removeValue(forKey: id) { try? FileManager.default.removeItem(at: folder) }
        }
        saveQueue(); publish()
    }
    private func progress(_ id: String, _ done: Int64) { if let i = index(id) { entries[i].done = done }; publish(force: false) }
    func clearFinished() { queue.async { self.entries.removeAll { switch $0.state { case .done, .failed, .cancelled: return true; default: return false } }; self.publish() } }
    func connection(_ value: Bool) { queue.async { self.connected = value
        if !value { for i in self.entries.indices where self.entries[i].direction == .outgoing && self.entries[i].state == .active && self.sessions[self.entries[i].id] == nil { self.entries[i].state = .queued }; self.publish() }
        if value { self.offerNext() } } }
    func enqueue(_ urls: [URL], dir: String? = nil) { queue.async {
        for url in urls {
            let id = UUID().uuidString.lowercased(); self.folders[id] = dir
            self.entries.append(Transfer(id: id, name: FileNames.sanitize(url.lastPathComponent), direction: .outgoing, total: 0, done: 0, state: .queued))
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                self.entries[self.entries.count - 1].state = .failed(reason: "Directories are not supported")
            } else { self.sources[id] = url; self.rememberTemporary(id, url) }
        }
        self.saveQueue(); self.publish(); self.offerNext()
    } }
    private func hash(_ url: URL) throws -> (Int64, String) {
        let f = try FileHandle(forReadingFrom: url); defer { try? f.close() }
        let before = try Stamp(f)
        var hash = SHA256(); var count: Int64 = 0
        while try autoreleasepool(invoking: {
            guard let data = try f.read(upToCount: chunk), !data.isEmpty else { return false }
            hash.update(data: data); count += Int64(data.count); return true
        }) {}
        guard try Stamp(f) == before, count == before.size else { throw Changed() }
        return (count, hash.finalize().map { String(format: "%02x", $0) }.joined())
    }
    private func offerNext() {
        guard connected, !entries.contains(where: { $0.direction == .outgoing && $0.state == .active }),
              let item = entries.first(where: { $0.direction == .outgoing && $0.state == .queued }), let url = sources[item.id] else { return }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            guard values.isDirectory != true else { state(item.id, .failed(reason: "Directories are not supported")); sources[item.id] = nil; offerNext(); return }
            guard values.isRegularFile == true else { throw WireError.invalid }
            let (size, sha) = try hash(url)
            guard size <= 1 << 50 else { throw WireError.invalid }
            if let previous = offers[item.id], previous.size != size || previous.sha256 != sha { fail(item.id, "changed"); return }
            let offer = Message("file_offer", name: item.name, id: item.id, size: size, sha256: sha, dir: folders[item.id])
            offers[item.id] = offer
            if let i = index(item.id) { entries[i].total = size; entries[i].state = .active }
            saveQueue(); publish(); control(offer)
        } catch is Changed { fail(item.id, "changed") }
        catch { fail(item.id, FileManager.default.fileExists(atPath: url.path) ? "io" : "not_found") }
    }
    func cancel(_ id: String, notify: Bool = true) { queue.async { self.cancelLocked(id, notify: notify) } }
    private func cancelLocked(_ id: String, notify: Bool) {
        guard validID(id) else { return }
        guard let i = index(id) else { deletePartial(id); return }
        guard entries[i].state != .done, entries[i].state != .cancelled else { return }
        if notify { control(Message("file_cancel", id: id)) }
        finishSession(id); deletePartial(id); sources[id] = nil; offers[id] = nil; state(id, .cancelled); offerNext()
    }
    func forget() { queue.async {
        self.connected = false
        for item in self.entries { self.cancelLocked(item.id, notify: false) }
        self.receipts.removeAll(); try? FileManager.default.removeItem(at: self.directory.appendingPathComponent("receipts.json"))
        for url in (try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: url) }
    } }
    func tick() { queue.async {
        if Date().timeIntervalSince(self.lastCleanup) > 3600 { try? self.cleanup() }
        for (id, session) in self.sessions where Date().timeIntervalSince(session.touched) >= 30 { self.disconnectedLocked(id, session) } } }
    func disconnected(_ connection: NWConnection) { queue.async {
        for (id, s) in self.sessions where s.connection === connection { self.disconnectedLocked(id, s) }
    } }
    private func disconnectedLocked(_ id: String, _ s: Session) {
        guard sessions[id] === s else { return }; finishSession(id)
        if let i = index(id), entries[i].state == .active {
            state(id, .queued)
            // The control connection may still be up: offer again instead of waiting for a reconnect.
            queue.asyncAfter(deadline: .now() + 2) { self.offerNext() }
        }
    }
    private func finishSession(_ id: String) { let s = sessions.removeValue(forKey: id); try? s?.file?.close(); s?.file = nil; s?.close() }
    private func fail(_ id: String, _ reason: String) {
        finishSession(id); sources[id] = nil
        if let i = index(id), entries[i].state != .done && entries[i].state != .cancelled { state(id, .failed(reason: reason)) }
        offerNext()
    }
    private func partial(_ id: String) -> URL { directory.appendingPathComponent(id + ".part") }
    private func manifest(_ id: String) -> URL { directory.appendingPathComponent(id + ".json") }
    private func deletePartial(_ id: String) { try? FileManager.default.removeItem(at: partial(id)); try? FileManager.default.removeItem(at: manifest(id)) }
    private func validID(_ id: String) -> Bool { UUID(uuidString: id)?.uuidString.lowercased() == id }
    func accept(_ message: Message, connection: NWConnection, close: @escaping @Sendable () -> Void) { queue.async {
        guard let id = message.id, self.validID(id) else { close(); return }
        if message.type == "file_error" {
            if self.offers[id] != nil, self.sources[id] != nil { self.fail(id, message.reason ?? "io") }; close(); return
        }
        if message.type == "file_done" {
            if self.offers[id] != nil, let i = self.index(id), self.entries[i].direction == .outgoing, [.active, .queued].contains(self.entries[i].state) {
                self.finishSession(id); self.entries[i].done = self.entries[i].total; self.sources[id] = nil; self.state(id, .done); self.offerNext()
            }
            close(); return
        }
        let direction: TransferDirection = message.type == "file_offer" ? .incoming : .outgoing
        // The phone asking again for the same file means its earlier connection is dead, even if this side has not noticed yet.
        if self.sessions[id] != nil, let i = self.index(id), self.entries[i].direction == direction { self.finishSession(id) }
        guard self.sessions.count < 4, self.sessions[id] == nil else { self.reply(Message("file_error", id: id, reason: "busy"), connection, close: close); return }
        if let i = self.index(id), self.entries[i].direction != direction {
            self.reply(Message("file_error", id: id, reason: "busy"), connection, close: close); return
        }
        guard !self.sessions.keys.contains(where: { key in self.index(key).map { self.entries[$0].direction == direction } ?? false }) else { self.reply(Message("file_error", id: id, reason: "busy"), connection, close: close); return }
        let session = Session(connection, close: close); self.sessions[id] = session
        if message.type == "file_offer" { self.receiveOffer(message, id, session) }
        else if message.type == "file_get" { self.sendFile(message, id, session) }
        else { self.finishSession(id) }
    } }
    private func reply(_ m: Message, _ c: NWConnection, close: @escaping @Sendable () -> Void) {
        guard let data = try? Framing.encode(m) else { close(); return }
        c.send(content: data, completion: .contentProcessed { _ in close() })
    }
    private func send(_ m: Message, _ id: String, _ s: Session, next: @escaping @Sendable () -> Void) {
        guard let data = try? Framing.encode(m) else { disconnectedLocked(id, s); return }
        s.connection.send(content: data, completion: .contentProcessed { error in self.queue.async {
            guard self.sessions[id] === s else { return }
            if error != nil { self.disconnectedLocked(id, s) } else { s.touched = Date(); next() }
        } })
    }
    private func error(_ id: String, _ s: Session, _ reason: String) {
        reply(Message("file_error", id: id, reason: reason), s.connection) { self.queue.async { if self.sessions[id] === s { self.fail(id, reason) } } }
    }
    private func receiveOffer(_ m: Message, _ id: String, _ s: Session) {
        guard let size = m.size, (0...(Int64(1) << 50)).contains(size), let sha = m.sha256, sha.count == 64, sha.allSatisfy({ "0123456789abcdef".contains($0) }), let name = m.name else { finishSession(id); return }
        if let r = receipts[id] {
            guard r.offer.size == size, r.offer.sha256 == sha, r.offer.dir == m.dir else { error(id, s, "changed"); return }
            send(Message("file_done", name: r.path.lastPathComponent, id: id), id, s) { self.finishSession(id) }; return
        }
        if let i = index(id), entries[i].state == .cancelled { error(id, s, "cancelled"); return }
        let entry = Transfer(id: id, name: FileNames.sanitize(name), direction: .incoming, total: size, done: 0, state: .active)
        if let i = index(id) { entries[i] = entry } else { entries.append(entry) }; publish()
        do {
            let folder = try FileNames.openFolder(downloads, dir: m.dir); Darwin.close(folder)
            let previous = (try? Data(contentsOf: manifest(id))).flatMap { try? JSONDecoder().decode(Message.self, from: $0) }
            if previous?.size != size || previous?.sha256 != sha || previous?.dir != m.dir { deletePartial(id) }
            if !FileManager.default.fileExists(atPath: partial(id).path) {
                guard FileManager.default.createFile(atPath: partial(id).path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw WireError.invalid }
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: partial(id).path)
            s.file = try FileHandle(forWritingTo: partial(id)); s.done = Int64(try s.file!.seekToEnd())
            guard s.done <= size else { deletePartial(id); throw WireError.invalid }
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            let free = (try FileManager.default.attributesOfFileSystem(forPath: directory.path)[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            let downloadFree = (try FileManager.default.attributesOfFileSystem(forPath: downloads.path)[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            guard min(free, downloadFree) >= size - s.done else { error(id, s, "no_space"); return }
            try JSONEncoder().encode(m).write(to: manifest(id), options: .atomic)
            offers[id] = m
            progress(id, s.done)
            send(Message("file_accept", id: id, offset: s.done), id, s) { self.receiveBytes(id, s) }
        } catch { self.error(id, s, "io") }
    }
    private func receiveBytes(_ id: String, _ s: Session) {
        guard sessions[id] === s, let size = offers[id]?.size else { return }
        if s.done == size { verify(id, s); return }
        s.connection.receive(minimumIncompleteLength: 1, maximumLength: Int(min(Int64(chunk), size - s.done))) { data, _, eof, error in self.queue.async {
            guard self.sessions[id] === s else { return }
            do {
                if let data, !data.isEmpty { try s.file?.write(contentsOf: data); s.done += Int64(data.count); s.touched = Date(); self.progress(id, s.done) }
                if s.done == size { self.verify(id, s) }
                else if eof || error != nil { self.disconnectedLocked(id, s) }
                else { self.receiveBytes(id, s) }
            } catch { self.error(id, s, "io") }
        } }
    }
    private func verify(_ id: String, _ s: Session) {
        do {
            try s.file?.synchronize(); try s.file?.close(); s.file = nil
            let (size, sha) = try hash(partial(id))
            guard size == offers[id]?.size, sha == offers[id]?.sha256 else { deletePartial(id); error(id, s, "hash_mismatch"); return }
            guard let i = index(id), let offer = offers[id] else { throw WireError.invalid }
            let name = entries[i].name, ext = (name as NSString).pathExtension
            let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
            let folder = try FileNames.openFolder(downloads, dir: offer.dir)
            defer { Darwin.close(folder) }
            let parent = try FileNames.folderURL(downloads, dir: offer.dir)
            var n = 0; var target: URL
            while true {
                let suffix = n == 0 ? "" : " (\(n))"
                target = parent.appendingPathComponent(stem + suffix + (ext.isEmpty ? "" : "." + ext))
                // RENAME_EXCL atomically publishes on the same volume and never replaces a destination.
                if renameatx_np(AT_FDCWD, partial(id).path, folder, target.lastPathComponent, UInt32(RENAME_EXCL)) == 0 { break }
                if errno == EEXIST { n += 1; continue }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            receipts[id] = Receipt(offer: offer, path: target)
            try JSONEncoder().encode(receipts).write(to: directory.appendingPathComponent("receipts.json"), options: .atomic)
            try? FileManager.default.removeItem(at: manifest(id))
            entries[i].finalPath = target; entries[i].name = target.lastPathComponent; entries[i].done = size; state(id, .done)
            send(Message("file_done", name: target.lastPathComponent, id: id), id, s) { self.finishSession(id) }
        } catch { self.error(id, s, "io") }
    }
    private func sendFile(_ m: Message, _ id: String, _ s: Session) {
        if let i = index(id), case .failed(let reason) = entries[i].state { error(id, s, reason); return }
        guard let offer = offers[id], let size = offer.size, let url = sources[id], let offset = m.offset, (0...size).contains(offset), let i = index(id), [.active, .queued].contains(entries[i].state) else { error(id, s, "not_found"); return }
        state(id, .active)
        do {
            s.file = try FileHandle(forReadingFrom: url)
            s.stamp = try Stamp(s.file!)
            let (actualSize, sha) = try hash(url)
            guard try Stamp(s.file!) == s.stamp else { throw Changed() }
            guard actualSize == size, sha == offer.sha256 else { error(id, s, "changed"); return }
            try s.file?.seek(toOffset: UInt64(offset)); s.done = offset
            send(Message("file_data", id: id, offset: offset), id, s) { self.sendBytes(id, s) }
        } catch is Changed { self.error(id, s, "changed") }
        catch { self.error(id, s, FileManager.default.fileExists(atPath: url.path) ? "io" : "not_found") }
    }
    private func sendBytes(_ id: String, _ s: Session) {
        guard sessions[id] === s, let size = offers[id]?.size else { return }
        do {
            // Once raw bytes start, only closing is safe: a framed error would be mistaken for file bytes.
            guard let f = s.file, try Stamp(f) == s.stamp else { fail(id, "changed"); return }
            if s.done == size { readResult(id, s, header: true); return }
            guard let data = try s.file?.read(upToCount: Int(min(Int64(chunk), size - s.done))), !data.isEmpty else { fail(id, "changed"); return }
            s.connection.send(content: data, completion: .contentProcessed { error in self.queue.async {
                guard self.sessions[id] === s else { return }
                if error != nil { self.disconnectedLocked(id, s); return }
                s.done += Int64(data.count); s.touched = Date(); self.progress(id, s.done); self.sendBytes(id, s)
            } })
        } catch { fail(id, "io") }
    }
    private func readResult(_ id: String, _ s: Session, header: Bool, count: Int = 4) {
        s.connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in self.queue.async {
            guard self.sessions[id] === s else { return }
            guard error == nil, let data, data.count == count else { self.disconnectedLocked(id, s); return }
            s.touched = Date()
            if header { guard let n = try? Framing.length(data) else { self.disconnectedLocked(id, s); return }; self.readResult(id, s, header: false, count: n); return }
            guard let m = try? Framing.decode(data), m.id == id else { self.disconnectedLocked(id, s); return }
            if m.type == "file_done" { self.finishSession(id); self.sources[id] = nil; self.state(id, .done); self.offerNext() }
            else if m.type == "file_error" { self.fail(id, m.reason ?? "io") }
            else { self.disconnectedLocked(id, s) }
        } }
    }
}


extension FileNames {
    static func components(_ dir: String?) throws -> [String] {
        guard let dir, !dir.isEmpty else { return [] }
        let parts = dir.components(separatedBy: "/")
        guard !parts.contains("."), !parts.contains("..") else { throw WireError.invalid }
        return parts.map(sanitize)
    }
    static func folderURL(_ root: URL, dir: String?) throws -> URL {
        try components(dir).reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
    }
    static func openFolder(_ root: URL, dir: String?) throws -> Int32 {
        let parts = try components(dir)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The root itself may be a link the user made (a moved Downloads folder).
        var fd = open(root.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw WireError.invalid }
        do {
            for part in parts {
                if mkdirat(fd, part, 0o755) != 0 && errno != EEXIST { throw WireError.invalid }
                let next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard next >= 0 else { throw WireError.invalid }
                Darwin.close(fd); fd = next
            }
            return fd
        } catch { Darwin.close(fd); throw error }
    }
}

import Foundation
import Network

/// A WebDAV server on this Mac only, so that Finder can show the phone's storage as a volume.
/// Hidden files Finder adds to every volume (.DS_Store, ._name) stay in memory and never reach the phone.
public final class WebDAVServer: @unchecked Sendable {
    public let user = "wasla"
    public let password: String
    private let backend: any DiskBackend
    private let queue = DispatchQueue(label: "dev.wasla.webdav")
    private var listener: NWListener?
    private let store: DavStore
    /// The volume is named after the last part of the address.
    public static let volume = "Wasla Phone"

    public init(backend: any DiskBackend) {
        self.backend = backend
        password = UUID().uuidString
        store = DavStore(backend)
    }
    /// Starts listening on 127.0.0.1 and returns the address to mount.
    public func start() async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            Task { await self.serve(HTTPConnection(connection)) }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: listener?.stateUpdateHandler = nil; done.resume(returning: listener?.port?.rawValue ?? 0)
                case .failed(let error): listener?.stateUpdateHandler = nil; done.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        var components = URLComponents()
        components.scheme = "http"; components.host = "127.0.0.1"; components.port = Int(port); components.path = "/" + Self.volume
        return components.url!
    }
    public func stop() { listener?.cancel(); listener = nil }

    private func serve(_ http: HTTPConnection) async {
        defer { http.close() }
        do {
            while let request = try await http.request() {
                guard request.headers["authorization"] == "Basic " + Data("\(user):\(password)".utf8).base64EncodedString() else {
                    try await http.discardBody(request)
                    try await http.respond(401, ["WWW-Authenticate": "Basic realm=\"Wasla\""])
                    continue
                }
                try await handle(request, http)
            }
        } catch { /* The connection is closed; Finder opens another. */ }
    }

    /// The path inside the volume, or nil for an address outside it.
    static func path(_ target: String) -> String? {
        var raw = target
        if let url = URLComponents(string: target), url.scheme != nil { raw = url.percentEncodedPath }
        guard let decoded = raw.components(separatedBy: "?")[0].removingPercentEncoding else { return nil }
        var parts = decoded.split(separator: "/").map(String.init)
        guard parts.first == volume, !parts.contains(".."), !parts.contains("."), !decoded.contains("\0") else { return nil }
        parts.removeFirst()
        return parts.joined(separator: "/")
    }
    private static func status(_ error: DiskError) -> Int {
        switch error.reason {
        case "not_found": 404
        case "exists": 405
        case "no_space": 507
        case "not_allowed", "disabled", "invalid_path": 403
        default: 503
        }
    }

    private func handle(_ request: HTTPRequest, _ http: HTTPConnection) async throws {
        if request.method == "PUT" { return try await put(request, http) }
        try await http.discardBody(request)
        if request.method == "OPTIONS" {
            return try await http.respond(200, ["DAV": "1, 2", "MS-Author-Via": "DAV", "Allow": "OPTIONS, GET, HEAD, PUT, DELETE, MKCOL, MOVE, PROPFIND, PROPPATCH, LOCK, UNLOCK"])
        }
        guard let path = Self.path(request.target) else {
            // Finder also asks about the server's root before the volume.
            if request.method == "PROPFIND" && request.target.split(separator: "/").isEmpty {
                return try await multistatus(http, [Self.entry("/", RemoteEntry(name: "", isDirectory: true, size: 0, modified: Date()))])
            }
            return try await http.respond(404)
        }
        do {
            switch request.method {
            case "PROPFIND":
                let item = try await store.stat(path)
                if path.isEmpty { _ = try await store.list("") }
                var responses = [Self.entry(Self.href(path, folder: item.isDirectory), item, extra: item.isDirectory ? store.quota : "")]
                if item.isDirectory && request.headers["depth"] != "0" {
                    for child in try await store.list(path) {
                        responses.append(Self.entry(Self.href(path.isEmpty ? child.name : path + "/" + child.name, folder: child.isDirectory), child))
                    }
                }
                try await multistatus(http, responses)
            case "PROPPATCH":
                try await multistatus(http, ["<D:response><D:href>\(Self.href(path, folder: false))</D:href><D:propstat><D:prop/><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"])
            case "GET", "HEAD": try await get(request, path, http)
            case "MKCOL":
                try await store.makeFolder(path); try await http.respond(201)
            case "DELETE":
                try await store.delete(path); try await http.respond(204)
            case "MOVE":
                guard let destination = request.headers["destination"], let to = Self.path(destination) else { return try await http.respond(403) }
                let existed = (try? await store.stat(to)) != nil
                if existed && request.headers["overwrite"] == "F" { return try await http.respond(412) }
                try await store.move(path, to: to); try await http.respond(existed ? 204 : 201)
            case "LOCK":
                // One client, this Mac, so a lock only has to be granted.
                let token = "opaquelocktoken:" + UUID().uuidString
                var created = false
                if (try? await store.stat(path)) == nil { try await store.write(path, from: nil, size: 0); created = true }
                let body = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:prop xmlns:D=\"DAV:\"><D:lockdiscovery><D:activelock><D:locktype><D:write/></D:locktype><D:lockscope><D:exclusive/></D:lockscope><D:depth>0</D:depth><D:timeout>Second-600</D:timeout><D:locktoken><D:href>\(token)</D:href></D:locktoken></D:activelock></D:lockdiscovery></D:prop>"
                try await http.respond(created ? 201 : 200, ["Content-Type": "application/xml; charset=utf-8", "Lock-Token": "<\(token)>"], Data(body.utf8))
            case "UNLOCK": try await http.respond(204)
            default: try await http.respond(501)
            }
        } catch let error as DiskError { try await http.respond(Self.status(error)) }
    }

    private func get(_ request: HTTPRequest, _ path: String, _ http: HTTPConnection) async throws {
        let item = try await store.stat(path)
        guard !item.isDirectory else { return try await http.respond(405) }
        var offset: Int64 = 0, length = item.size, code = 200
        var headers = ["Content-Type": "application/octet-stream", "Accept-Ranges": "bytes", "Last-Modified": Self.date(item.modified)]
        if let range = request.headers["range"], range.hasPrefix("bytes=") {
            let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            if parts.count == 2 {
                if let first = Int64(parts[0]), first >= 0 {
                    guard first < item.size else { return try await http.respond(416, ["Content-Range": "bytes */\(item.size)"]) }
                    offset = first; length = min(Int64(parts[1]) ?? item.size - 1, item.size - 1) - first + 1
                } else if let suffix = Int64(parts[1]), suffix > 0 { length = min(suffix, item.size); offset = item.size - length }
                if offset != 0 || length != item.size { code = 206; headers["Content-Range"] = "bytes \(offset)-\(offset + length - 1)/\(item.size)" }
            }
        }
        if request.method == "HEAD" || length <= 0 { return try await http.head(code, headers, length: max(0, length)) }
        if let data = store.hidden(path) { return try await http.respond(code, headers, data.dropFirst(Int(offset)).prefix(Int(length))) }
        let stream = try await backend.read(path, offset: offset, length: length)
        defer { stream.close() }
        // The file may have changed since it was listed; a shorter answer must not look complete.
        guard stream.length == length else { store.forget(); return try await http.respond(503) }
        try await http.head(code, headers, length: length)
        while let chunk = try await stream.next() { try await http.send(chunk) }
    }

    private func put(_ request: HTTPRequest, _ http: HTTPConnection) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-put-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw DiskError("io") }
        let handle = try FileHandle(forWritingTo: file)
        var size: Int64 = 0
        try await http.body(request) { data in try handle.write(contentsOf: data); size += Int64(data.count) }
        try handle.close()
        guard let path = Self.path(request.target), !path.isEmpty else { return try await http.respond(403) }
        do {
            let existed = (try? await store.stat(path)) != nil
            try await store.write(path, from: file, size: size)
            try await http.respond(existed ? 204 : 201)
        } catch let error as DiskError { try await http.respond(Self.status(error)) }
    }

    private static func href(_ path: String, folder: Bool) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "&;+")
        let full = "/" + volume + (path.isEmpty ? "" : "/" + path) + (folder ? "/" : "")
        return full.addingPercentEncoding(withAllowedCharacters: allowed) ?? full
    }
    private static func date(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return format.string(from: date)
    }
    private static func entry(_ href: String, _ item: RemoteEntry, extra: String = "") -> String {
        let kind = item.isDirectory ? "<D:resourcetype><D:collection/></D:resourcetype>" : "<D:resourcetype/><D:getcontentlength>\(item.size)</D:getcontentlength>"
        return "<D:response><D:href>\(href)</D:href><D:propstat><D:prop>\(kind)\(extra)<D:getlastmodified>\(date(item.modified))</D:getlastmodified></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
    }
    private func multistatus(_ http: HTTPConnection, _ responses: [String]) async throws {
        let body = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">" + responses.joined() + "</D:multistatus>"
        try await http.respond(207, ["Content-Type": "application/xml; charset=utf-8"], Data(body.utf8))
    }
}

/// Listings for a few seconds (Finder asks for each file again and again) and the hidden files kept here.
final class DavStore: @unchecked Sendable {
    private let backend: any DiskBackend
    private let lock = NSLock()
    private var listings: [String: (at: Date, entries: [RemoteEntry])] = [:]
    private var memory: [String: (data: Data, at: Date)] = [:]
    private var space: (free: Int64, total: Int64)?
    /// Properties that tell Finder how much room is left.
    var quota: String {
        guard let space = lock.withLock({ space }) else { return "" }
        return "<D:quota-available-bytes>\(space.free)</D:quota-available-bytes><D:quota-used-bytes>\(max(0, space.total - space.free))</D:quota-used-bytes>"
    }
    init(_ backend: any DiskBackend) { self.backend = backend }

    private static func split(_ path: String) -> (parent: String, name: String) {
        guard let slash = path.lastIndex(of: "/") else { return ("", path) }
        return (String(path[..<slash]), String(path[path.index(after: slash)...]))
    }
    private static func isHidden(_ path: String) -> Bool { path.split(separator: "/").contains { $0.hasPrefix(".") } }
    func forget() { lock.withLock { listings = [:] } }
    func hidden(_ path: String) -> Data? { lock.withLock { memory[path]?.data } }
    func list(_ path: String) async throws -> [RemoteEntry] {
        if let cached = lock.withLock({ listings[path] }), -cached.at.timeIntervalSinceNow < 3 { return cached.entries }
        let listing = try await backend.list(path)
        let entries = listing.entries.filter { !$0.name.hasPrefix(".") }
        lock.withLock {
            listings[path] = (Date(), entries)
            if let free = listing.free, let total = listing.total { space = (free, total) }
        }
        return entries
    }
    func stat(_ path: String) async throws -> RemoteEntry {
        if path.isEmpty { return RemoteEntry(name: "", isDirectory: true, size: 0, modified: Date()) }
        let (parent, name) = Self.split(path)
        if Self.isHidden(path) {
            guard let file = lock.withLock({ memory[path] }) else { throw DiskError("not_found") }
            return RemoteEntry(name: name, isDirectory: false, size: Int64(file.data.count), modified: file.at)
        }
        let entries = try await list(parent)
        // Android's storage ignores case, and so does Finder.
        guard let entry = entries.first(where: { $0.name == name }) ?? entries.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
        else { throw DiskError("not_found") }
        return entry
    }
    func write(_ path: String, from file: URL?, size: Int64) async throws {
        if Self.isHidden(path) {
            guard size <= 1_000_000 else { throw DiskError("no_space") }
            let data = try file.map { try Data(contentsOf: $0) } ?? Data()
            lock.withLock { if memory.count > 2000 { memory = [:] }; memory[path] = (data, Date()) }
            return
        }
        defer { forget() }
        if let file { try await backend.write(path, from: file, size: size) }
        else {
            let empty = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-empty-" + UUID().uuidString)
            try Data().write(to: empty)
            defer { try? FileManager.default.removeItem(at: empty) }
            try await backend.write(path, from: empty, size: 0)
        }
    }
    func makeFolder(_ path: String) async throws {
        guard !Self.isHidden(path) else { throw DiskError("not_allowed") }
        defer { forget() }
        try await backend.makeFolder(path)
    }
    func delete(_ path: String) async throws {
        if Self.isHidden(path) { lock.withLock { _ = memory.removeValue(forKey: path) }; return }
        defer { forget() }
        try await backend.delete(path)
    }
    func move(_ path: String, to: String) async throws {
        switch (Self.isHidden(path), Self.isHidden(to)) {
        case (true, true): lock.withLock { memory[to] = memory.removeValue(forKey: path) }
        case (false, false):
            defer { forget() }
            try await backend.move(path, to: to)
        // Safe saves rename a hidden temporary file over the real one.
        case (true, false):
            guard let data = hidden(path) else { throw DiskError("not_found") }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-move-" + UUID().uuidString)
            try data.write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            try await write(to, from: file, size: Int64(data.count))
            lock.withLock { _ = memory.removeValue(forKey: path) }
        case (false, true): throw DiskError("not_allowed")
        }
    }
}

struct HTTPRequest { let method, target: String; let headers: [String: String] }

/// Just enough HTTP/1.1 for the WebDAV client in macOS.
final class HTTPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private var buffer = Data()
    init(_ connection: NWConnection) { self.connection = connection }
    func close() { connection.cancel() }

    private func fill() async throws -> Bool {
        try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, complete, error in
                if let data, !data.isEmpty { self.buffer.append(data); done.resume(returning: true) }
                else if let error { done.resume(throwing: error) }
                else { done.resume(returning: !complete) }
            }
        }
    }
    /// nil when the client is done with the connection.
    private func line() async throws -> String? {
        while true {
            if let end = buffer.firstRange(of: Data("\r\n".utf8)) {
                let text = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
                buffer = Data(buffer[end.upperBound...])
                return text
            }
            guard buffer.count < 65_536, try await fill() else { return nil }
        }
    }
    func request() async throws -> HTTPRequest? {
        guard let first = try await line() else { return nil }
        let parts = first.split(separator: " ").map(String.init)
        guard parts.count == 3 else { return nil }
        var headers: [String: String] = [:]
        while true {
            guard let text = try await line(), headers.count < 100 else { return nil }
            if text.isEmpty { break }
            guard let colon = text.firstIndex(of: ":") else { return nil }
            headers[text[..<colon].lowercased()] = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return HTTPRequest(method: parts[0], target: parts[1], headers: headers)
    }
    private func consume(_ count: Int64, _ sink: (Data) throws -> Void) async throws {
        var left = count
        while left > 0 {
            if buffer.isEmpty { guard try await fill() else { throw DiskError("io") }; continue }
            let part = buffer.prefix(Int(min(Int64(buffer.count), left)))
            try sink(Data(part))
            left -= Int64(part.count)
            buffer = Data(buffer.dropFirst(part.count))
        }
    }
    func body(_ request: HTTPRequest, _ sink: (Data) throws -> Void) async throws {
        if request.headers["expect"]?.lowercased() == "100-continue" { try await send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)) }
        if request.headers["transfer-encoding"]?.lowercased() == "chunked" {
            while true {
                guard let text = try await line(), let size = Int64(text.components(separatedBy: ";")[0], radix: 16), size >= 0 else { throw DiskError("io") }
                if size == 0 { while let trailer = try await line(), !trailer.isEmpty {}; return }
                try await consume(size, sink)
                _ = try await line()
            }
        }
        try await consume(max(0, Int64(request.headers["content-length"] ?? "0") ?? 0), sink)
    }
    func discardBody(_ request: HTTPRequest) async throws { try await body(request) { _ in } }
    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }
    func head(_ status: Int, _ headers: [String: String] = [:], length: Int64) async throws {
        var text = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\nContent-Length: \(length)\r\n"
        for (name, value) in headers { text += "\(name): \(value)\r\n" }
        try await send(Data((text + "\r\n").utf8))
    }
    func respond(_ status: Int, _ headers: [String: String] = [:], _ body: Data = Data()) async throws {
        try await head(status, headers, length: Int64(body.count))
        if !body.isEmpty { try await send(body) }
    }
}

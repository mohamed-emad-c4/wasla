import Foundation
import Network
import Security
import Darwin

public struct ServerStatus: Sendable {
    public let uri: String?
    public let peer: String?
    public let connected: Bool
    public let error: String?
}
// Every mutable field, including connection state, belongs to queue.
public final class Server: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.wasla.server")
    private let identity: Identity
    private let name: String
    private let loopbackQR: Bool
    private var pairing: PairingState
    private var listener: NWListener?
    private var monitor: NWPathMonitor?
    private var timer: DispatchSourceTimer?
    private var connections: [UUID: Link] = [:]
    private var active: UUID?
    private var port: UInt16 = 0
    private var generation = 0
    private var running = false
    private var lastError: String?
    private var knownHosts: [String] = []
    private var files: FileTransfers!
    /// Thread-safe snapshot. transferUpdate delivers changes on the file queue; UI callers hop to MainActor.
    public var transfers: [Transfer] { files.transfers }
    public func send(urls: [URL], toFolder dir: String? = nil) { files.enqueue(urls, dir: dir) }
    public func clearFinishedTransfers() { files.clearFinished() }
    /// Delivers the saved history now and after every change, on the file queue.
    public func onHistory(_ handler: @escaping @Sendable ([TransferRecord]) -> Void) { files.onHistory(handler) }
    public func clearHistory() { files.clearHistory() }
    /// Where converted photo copies go until they are sent.
    public var convertedFolder: URL { files.converted }
    private var browsing = BrowseState()
    let diskGate = DiskGate(4)
    private var diskPending: [String: (deadline: Date, done: @Sendable (Result<DiskAnswer, DiskError>) -> Void)] = [:]
    /// Sends one disk request and waits for the phone's first answer to it.
    func disk(_ request: DiskWire) async throws -> DiskAnswer {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                var wire = request; wire.req = UUID().uuidString.lowercased()
                guard let id = self.active else { done.resume(throwing: DiskError("notConnected")); return }
                guard let data = try? JSONEncoder().encode(wire), let frame = try? Framing.wrap(data) else { done.resume(throwing: DiskError("invalid_path")); return }
                self.diskPending[wire.req] = (Date().addingTimeInterval(30), { @Sendable (result: Result<DiskAnswer, DiskError>) in done.resume(with: result) })
                self.connections[id]?.connection.send(content: frame, completion: .contentProcessed { [weak self] error in if error != nil { self?.drop(id) } })
            }
        }
    }
    private func diskFinish(_ req: String, _ result: Result<DiskAnswer, DiskError>) { diskPending.removeValue(forKey: req)?.done(result) }
    /// Completion runs on the internal serial server queue; UI callers hop to MainActor.
    public func listFiles(path: String, completion: @escaping @Sendable (Result<FileListing, BrowseError>) -> Void) { queue.async {
        guard let id = self.active else { completion(.failure(.notConnected)); return }
        self.sendBrowse(self.browsing.list(path, completion: completion), to: id)
    } }
    /// Completion runs on the internal serial server queue. Split requests complete once with their total count.
    public func download(paths: [String], photo: PhotoSize = .original, completion: @escaping @Sendable (Result<Int, BrowseError>) -> Void) { queue.async {
        guard let id = self.active else { completion(.failure(.notConnected)); return }
        for wire in self.browsing.download(paths, photo: photo, completion: completion) { self.sendBrowse(wire, to: id) }
    } }
    private func sendBrowse(_ wire: BrowseWire?, to id: UUID) {
        guard let wire, let data = try? JSONEncoder().encode(wire), let frame = try? Framing.wrap(data) else { return }
        connections[id]?.connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if error != nil, let self { self.queue.async { self.drop(id) } }
        })
    }
    public func cancel(id: String) { files.cancel(id) }
    public func cancel(_ id: String) { cancel(id: id) }
    private var featureHandlers: [@Sendable (String, Data) -> Void] = []
    /// Feature messages from the authenticated phone: the type and the whole JSON object.
    public func onFeatureMessage(_ handler: @escaping @Sendable (String, Data) -> Void) { queue.async { self.featureHandlers.append(handler) } }
    /// Dropped when the phone is not connected.
    public func sendFeature<T: Encodable & Sendable>(_ message: T) { queue.async {
        guard let id = self.active, let data = try? JSONEncoder().encode(message), let frame = try? Framing.wrap(data) else { return }
        self.connections[id]?.connection.send(content: frame, completion: .contentProcessed { [weak self] error in if error != nil { self?.drop(id) } })
    } }
    /// The connected phone's IP address, or nil.
    public func phoneHost(_ completion: @escaping @Sendable (String?) -> Void) { queue.async {
        guard let id = self.active, case let .hostPort(host, _)? = self.connections[id]?.connection.currentPath?.remoteEndpoint else { completion(nil); return }
        completion("\(host)".components(separatedBy: "%").first)
    } }
    private var notifications = NotificationState()
    private var notificationListHandler: (@Sendable ([PhoneNotification]) -> Void)?
    private var notificationHandler: (@Sendable (PhoneEvent) -> Void)?
    private let update: @Sendable (ServerStatus) -> Void
    private struct Link {
        let connection: NWConnection
        var fingerprint: String?
        var authenticated = false
        var closing = false
        var data = false
        var disk = false
        let created = Date()
        var received = Date()
    }
    public init(directory: URL = Identity.defaultDirectory, name: String = Host.current().localizedName ?? "Mac", loopbackQR: Bool = false, downloads: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"), transferUpdate: @escaping @Sendable ([Transfer]) -> Void = { _ in }, update: @escaping @Sendable (ServerStatus) -> Void) throws {
        identity = try Identity(directory: directory); self.name = name; self.loopbackQR = loopbackQR; self.update = update
        let peerURL = directory.appendingPathComponent("peer.json")
        if FileManager.default.fileExists(atPath: peerURL.path) { pairing = PairingState(peer: try JSONDecoder().decode(Peer.self, from: Data(contentsOf: peerURL))) }
        else { pairing = PairingState() }
        try pairing.refresh()
        files = try FileTransfers(directory: directory, downloads: downloads, update: transferUpdate) { [weak self] message in
            guard let self else { return }; self.queue.async { if let id = self.active { self.send(message, to: id) } }
        }
    }
    public func start() { queue.async { guard !self.running else { return }; self.running = true; self.startLocked(); let m = NWPathMonitor(); self.monitor = m; // Restart only when the addresses really change: the monitor also fires once at start.
        self.knownHosts = Self.hosts()
        m.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            let hosts = Self.hosts()
            if hosts != self.knownHosts { self.knownHosts = hosts; self.restart() }
        }; m.start(queue: self.queue)
        let t = DispatchSource.makeTimerSource(queue: self.queue); self.timer = t; t.schedule(deadline: .now() + 1, repeating: 1); t.setEventHandler { [weak self] in self?.tick() }; t.resume()
    } }
    public func stop() { queue.async {
        self.running = false; self.generation += 1; self.monitor?.cancel(); self.monitor = nil
        self.timer?.cancel(); self.timer = nil; self.listener?.cancel(); self.listener = nil
        for id in Array(self.connections.keys) { self.drop(id) }
    } }
    /// Delivers an initial snapshot and every change on the internal serial server queue.
    public func onNotificationList(_ handler: @escaping @Sendable ([PhoneNotification]) -> Void) { queue.async { self.notificationListHandler = handler; handler(self.notifications.list) } }
    public func onNotification(_ handler: @escaping @Sendable (PhoneEvent) -> Void) { queue.async { self.notificationHandler = handler } }
    public func dismissNotification(_ key: String) { queue.async {
        if let message = self.notifications.dismiss(key, connected: self.active != nil) { self.sendNotification(message) }; self.notificationListHandler?(self.notifications.list)
    } }
    public func replyNotification(_ key: String, text: String) { queue.async {
        let result = self.notifications.reply(key, text: text, connected: self.active != nil)
        result.events.forEach { self.notificationHandler?($0) }
        if let message = result.message { self.sendNotification(message) }
    } }
    private func sendNotification(_ message: NotificationWire) {
        guard let id = active, let data = try? JSONEncoder().encode(message), let frame = try? Framing.wrap(data) else { return }
        connections[id]?.connection.send(content: frame, completion: .contentProcessed { [weak self] error in if error != nil { self?.drop(id) } })
    }
    private func clearNotifications() { notificationHandler?(notifications.reset()); notificationListHandler?(notifications.list) }
    public func recover() { queue.async { self.restart() } }
    public func forget() { queue.async {
        if let id = self.active { self.send(Message("unpair"), to: id, close: true) }
        self.files.forget()
        for id in Array(self.connections.keys) where self.connections[id]?.data == true { self.drop(id) }
        self.pairing.forget(); self.clearNotifications()
        do { try self.persist(); try self.pairing.refresh() } catch { self.listener?.cancel(); self.listener = nil }
        self.active = nil; self.browsing.disconnect(); self.publish()
    } }
    private func persist() throws {
        let url = identity.directory.appendingPathComponent("peer.json")
        if let peer = pairing.peer {
            try JSONEncoder().encode(peer).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    private func restart() {
        guard running else { return }
        generation += 1; listener?.cancel(); listener = nil
        for id in Array(connections.keys) { drop(id) }; port = 0; startLocked()
    }
    private func startLocked(fallback: Bool = false) {
        guard running, listener == nil else { return }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity.identity)!)
        sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            complete((SecTrustCopyCertificateChain(t) as? [SecCertificate])?.isEmpty == false)
        }, queue)
        let parameters = NWParameters(tls: tls)
        parameters.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: parameters, on: fallback ? .any : NWEndpoint.Port(rawValue: 47821)!)
            listener = l; let token = generation
            l.service = NWListener.Service(name: "Wasla-" + identity.id, type: "_wasla._tcp", txtRecord: NWTXTRecord(["id": identity.id, "v": "1"]))
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] state in
                guard let self, token == self.generation else { return }
                switch state {
                case .ready: self.lastError = nil; self.port = l.port?.rawValue ?? 0; self.publish()
                case .failed(let error), .waiting(let error):
                    self.lastError = error.localizedDescription; self.publish()
                    self.generation += 1; l.cancel(); self.listener = nil; self.port = 0
                    self.queue.asyncAfter(deadline: .now() + 1) { self.startLocked(fallback: true) }
                default: break
                }
            }
            l.start(queue: queue)
        } catch { lastError = error.localizedDescription; publish(); queue.asyncAfter(deadline: .now() + 1) { self.startLocked(fallback: true) } }
    }
    private func accept(_ c: NWConnection) {
        guard connections.values.filter({ !$0.authenticated }).count < 8 else { c.cancel(); return }
        let id = UUID(); connections[id] = Link(connection: c)
        c.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard let metadata = c.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { self.drop(id); return }
                var fp: String?
                sec_protocol_metadata_access_peer_certificate_chain(metadata.securityProtocolMetadata) { cert in
                    if fp == nil { fp = Identity.fingerprint(sec_certificate_copy_ref(cert).takeRetainedValue()) }
                }
                guard let fp else { self.drop(id); return }
                self.connections[id]?.fingerprint = fp; self.readHeader(id)
            case .failed, .cancelled: self.drop(id)
            default: break
            }
        }; c.start(queue: queue)
    }
    private func readHeader(_ id: UUID) {
        guard connections[id]?.closing == false, connections[id]?.data == false else { return }
        connections[id]?.connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, done, error in
            guard let self else { return }
            guard error == nil, !done, let data, let count = try? Framing.length(data) else { self.drop(id); return }
            self.connections[id]?.connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, done, error in
                guard let self else { return }
                guard error == nil, let data, data.count == count, let message = try? Framing.decode(data) else { self.drop(id); return }
                self.handle(message, data: data, id: id)
                if done { self.drop(id) } else { self.readHeader(id) }
            }
        }
    }
    private func handle(_ m: Message, data: Data, id: UUID) {
        guard let link = connections[id], !link.closing, let fp = link.fingerprint else { return }
        connections[id]?.received = Date()
        if !link.authenticated {
            if ["file_offer", "file_get", "file_done", "file_error"].contains(m.type) {
                guard pairing.peer?.fingerprint == fp, connections.values.filter({ $0.data && !$0.disk }).count < 4 else { drop(id); return }
                connections[id]?.data = true; connections[id]?.authenticated = true
                files.accept(m, connection: link.connection) { [weak self] in
                    guard let self else { return }; self.queue.async { self.drop(id) }
                }
                return
            }
            if m.type == "fs_data" || m.type == "fs_take" {
                guard pairing.peer?.fingerprint == fp, let wire = try? JSONDecoder().decode(DiskWire.self, from: data), diskPending[wire.req] != nil else { drop(id); return }
                connections[id]?.data = true; connections[id]?.disk = true; connections[id]?.authenticated = true
                let channel = DiskChannel(connection: link.connection) { [weak self] in
                    guard let self else { return }; self.queue.async { self.drop(id) }
                }
                diskFinish(wire.req, .success(.data(channel, length: max(0, wire.length ?? 0))))
                return
            }
            guard m.type == "hello" else { drop(id); return }
            let previous = pairing
            if let reason = pairing.hello(m, fingerprint: fp) { send(Message("reject", reason: reason), to: id, close: true); publish(); return }
            do { try persist() } catch { pairing = previous; drop(id); return }
            if previous.peer != nil && previous.peer?.fingerprint != pairing.peer?.fingerprint { files.forget(); clearNotifications(); for key in Array(connections.keys) where connections[key]?.data == true { drop(key) } }
            if let old = active, old != id { drop(old) }
            active = id; connections[id]?.authenticated = true
            send(Message("welcome", v: 1, name: name, id: identity.id), to: id); files.connection(true); publish(); return
        }
        guard id == active, !link.data, pairing.peer?.fingerprint == fp else { return }
        if m.type == "fs_ok" || m.type == "fs_error", let wire = try? JSONDecoder().decode(DiskWire.self, from: data), diskPending[wire.req] != nil {
            diskFinish(wire.req, m.type == "fs_ok" ? .success(.done) : .failure(DiskError(wire.reason ?? "io"))); return
        }
        if m.type.hasPrefix("fs_"), let wire = try? JSONDecoder().decode(BrowseWire.self, from: data) { browsing.receive(wire); return }
        switch m.type {
        case "ping": send(Message("pong"), to: id)
        case "file_cancel": if let transfer = m.id { files.cancel(transfer, notify: false) }
        case "unpair":
            files.forget()
            for key in Array(connections.keys) where connections[key]?.data == true { drop(key) }
            pairing.forget(); clearNotifications()
            do { try persist(); try pairing.refresh() } catch { listener?.cancel(); listener = nil }
            drop(id); publish()
        default:
            guard m.type.hasPrefix("notif_") else { featureHandlers.forEach { $0(m.type, data) }; break }
            guard id == active, let wire = try? JSONDecoder().decode(NotificationWire.self, from: data) else { break }
            let result = notifications.receive(wire)
            notificationListHandler?(notifications.list)
            result.events.forEach { notificationHandler?($0) }
            result.replies.forEach { sendNotification($0) }
        }
    }
    private func send(_ m: Message, to id: UUID, close: Bool = false) {
        guard let data = try? Framing.encode(m) else { drop(id); return }
        if close { connections[id]?.closing = true }
        connections[id]?.connection.send(content: data, completion: .contentProcessed { [weak self] error in if close || error != nil { self?.drop(id) } })
    }
    private func drop(_ id: UUID) {
        let c = connections.removeValue(forKey: id); c?.connection.cancel()
        if let c, c.data { files.disconnected(c.connection) }
        if active == id { active = nil; browsing.disconnect(); for req in Array(diskPending.keys) { diskFinish(req, .failure(DiskError("notConnected"))) }; files.connection(false); publish() }
    }
    private func tick() {
        let now = Date(); files.tick(); browsing.tick(now)
        for (req, item) in diskPending where item.deadline <= now { diskFinish(req, .failure(DiskError("timeout"))) }
        for (id, link) in connections where !link.data && now.timeIntervalSince(link.authenticated ? link.received : link.created) >= (link.authenticated ? 25 : 10) { drop(id) }
        if pairing.peer == nil && (pairing.code == nil || now >= pairing.expires) { try? pairing.refresh(now: now); publish() }
    }
    private func publish() {
        let hosts = loopbackQR ? ["127.0.0.1"] : Self.hosts()
        let uri = port > 0 && pairing.code != nil && !hosts.isEmpty ? PairingURI(fingerprint: identity.fingerprint, hosts: hosts, port: port, code: pairing.code!, id: identity.id, name: name).string : nil
        update(ServerStatus(uri: uri, peer: pairing.peer?.name, connected: active != nil, error: lastError))
    }
    private static func hosts() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }; defer { freeifaddrs(list) }
        var result = Set<String>(); var item = list
        while let p = item {
            defer { item = p.pointee.ifa_next }
            let i = p.pointee; let flags = Int32(i.ifa_flags); let name = String(cString: i.ifa_name)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, flags & IFF_POINTOPOINT == 0, !name.hasPrefix("utun"), let addr = i.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let host = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self); let parts = host.split(separator: ".").compactMap { Int($0) }
            if parts.count == 4 && (parts[0] == 10 || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 192 && parts[1] == 168)) { result.insert(host) }
        }
        return result.sorted()
    }
}

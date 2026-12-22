import Foundation
import Network

/// Hands the camera stream to Wasla's own Chrome extension: a WebSocket on this Mac only. A client needs
/// an allowed Origin and the secret token, and gets nothing unless the camera is on in Wasla.
///
/// Binary messages: `1` + the codec name, `2` + key flag + time (8 bytes, µs) + Annex B frame,
/// `3` + 48 kHz stereo 16-bit little-endian samples.
public final class BrowserCamera: @unchecked Sendable {
    public static let port: UInt16 = 47822
    private struct Client { let connection: NWConnection; var trusted = false; var waitingForKey = true; var queued = 0 }
    private let token: String
    private let origins: Set<String>
    private let queue = DispatchQueue(label: "dev.wasla.browser-camera")
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var config = Data()
    private var codec = ""

    public init(token: String, origins: Set<String>) { self.token = token; self.origins = origins }

    public func start(port: UInt16 = BrowserCamera.port) throws {
        let webSocket = NWProtocolWebSocket.Options()
        webSocket.maximumMessageSize = 1024
        let allowed = origins
        webSocket.setClientRequestHandler(queue) { _, headers in
            let ok = headers.contains { $0.name.caseInsensitiveCompare("Origin") == .orderedSame && allowed.contains($0.value) }
            return NWProtocolWebSocket.Response(status: ok ? .accept : .reject, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
    }
    public func stop() { queue.async {
        self.listener?.cancel(); self.listener = nil
        self.clients.values.forEach { $0.connection.cancel() }; self.clients = [:]
    } }

    private func accept(_ connection: NWConnection) {
        guard clients.count < 8 else { connection.cancel(); return }
        let id = UUID(); clients[id] = Client(connection: connection)
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.drop(id) } else if case .cancelled = state { self?.drop(id) }
        }
        connection.start(queue: queue)
        receive(id, connection)
    }
    private func drop(_ id: UUID) { clients.removeValue(forKey: id)?.connection.cancel() }
    private func receive(_ id: UUID, _ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, self.clients[id] != nil else { return }
            guard error == nil, let data, context != nil else { return self.drop(id) }
            if self.clients[id]?.trusted == false {
                guard String(decoding: data, as: UTF8.self) == self.token else { return self.drop(id) }
                self.clients[id]?.trusted = true
                if !self.codec.isEmpty { self.send(Data([1]) + Data(self.codec.utf8), to: id) }
            }
            self.receive(id, connection)
        }
    }
    private func send(_ data: Data, to id: UUID) {
        guard let connection = clients[id]?.connection else { return }
        clients[id]?.queued += data.count
        let context = NWConnection.ContentContext(identifier: "wasla", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.drop(id) } else { self?.clients[id]?.queued -= data.count }
        })
    }

    /// The codec name a browser's decoder wants, from the SPS.
    public static func codecName(_ config: Data) -> String? {
        guard let sps = H264Samples.units(config).first(where: { $0.first! & 0x1f == 7 }), sps.count >= 4 else { return nil }
        let bytes = [UInt8](sps)
        return String(format: "avc1.%02x%02x%02x", bytes[1], bytes[2], bytes[3])
    }
    static func isKey(_ frame: Data) -> Bool { H264Samples.units(frame).contains { $0.first! & 0x1f == 5 } }

    public func video(_ payload: Data, config isConfig: Bool) { queue.async {
        if isConfig {
            self.config = payload
            self.codec = Self.codecName(payload) ?? ""
            for (id, client) in self.clients where client.trusted { self.send(Data([1]) + Data(self.codec.utf8), to: id); self.clients[id]?.waitingForKey = true }
            return
        }
        guard !self.clients.isEmpty else { return }
        let key = Self.isKey(payload)
        var message = Data([2, key ? 1 : 0])
        withUnsafeBytes(of: Int64(DispatchTime.now().uptimeNanoseconds / 1000).bigEndian) { message.append(contentsOf: $0) }
        if key { message.append(self.config) }
        message.append(payload)
        for (id, client) in self.clients where client.trusted {
            // A slow browser skips to the next key frame instead of falling ever further behind.
            if client.queued > 4_000_000 { self.clients[id]?.waitingForKey = true; continue }
            if client.waitingForKey && !key { continue }
            self.clients[id]?.waitingForKey = false
            self.send(message, to: id)
        }
    } }
    public func audio(_ samples: Data) { queue.async {
        for (id, client) in self.clients where client.trusted && client.queued < 4_000_000 { self.send(Data([3]) + samples, to: id) }
    } }
    /// The camera was turned off.
    public func ended() { queue.async { self.config = Data(); self.codec = "" } }
}

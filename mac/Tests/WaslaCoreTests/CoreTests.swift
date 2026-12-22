import XCTest
import Foundation
import Network
import Security
@testable import WaslaCore

final class CoreTests: XCTestCase {
    func fixtures() throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("protocol/fixtures/messages.json"))) as! [String: Any]
    }
    func hex(_ string: String) -> Data { Data(stride(from: 0, to: string.count, by: 2).map { i in UInt8(String(string.dropFirst(i).prefix(2)), radix: 16)! }) }
    func testFixtures() throws {
        let f = try fixtures()
        for frame in f["frames"] as! [[String: String]] {
            let body = Data(frame["json"]!.utf8), bytes = hex(frame["hex"]!)
            XCTAssertEqual(try Framing.wrap(body), bytes)
            XCTAssertEqual(try Framing.length(bytes.prefix(4)), body.count)
            XCTAssertEqual(try Framing.decode(body).type, try Framing.decode(Data(bytes.dropFirst(4))).type)
        }
        for header in f["invalidFrameHeaders"] as! [String] { XCTAssertThrowsError(try Framing.length(hex(header))) }
        for message in f["messages"] as! [[String: Any]] {
            let data = try JSONSerialization.data(withJSONObject: message)
            let decoded = try Framing.decode(data)
            XCTAssertEqual(try Framing.decode(Data(Framing.encode(decoded).dropFirst(4))), decoded)
        }
        let uri = (f["pairingUri"] as! [String: Any])["uri"] as! String
        XCTAssertEqual(try PairingURI(uri).string, uri)
        var special = try PairingURI(uri); special.name = "A & B + # / العربية"
        XCTAssertEqual(try PairingURI(special.string), special)
        for invalid in f["invalidPairingUris"] as! [String] { XCTAssertThrowsError(try PairingURI(invalid)) }
        XCTAssertThrowsError(try Framing.decode(Data("[]".utf8)))
        XCTAssertThrowsError(try Framing.wrap(Data(repeating: 0, count: 65537)))
    }
    func testPairing() throws {
        let now = Date(); var s = PairingState(); try s.refresh(now: now)
        let code = s.code!
        XCTAssertEqual(s.hello(Message("hello", v: 1, name: "Phone"), fingerprint: "a", now: now), "not_paired")
        XCTAssertEqual(s.hello(Message("hello", v: 2, name: "Phone", code: code), fingerprint: "a", now: now), "bad_version")
        XCTAssertEqual(s.hello(Message("hello", v: 1, name: "Phone", code: "wrong"), fingerprint: "a", now: now), "bad_code")
        XCTAssertNil(s.hello(Message("hello", v: 1, name: "Phone", code: code), fingerprint: "a", now: now))
        XCTAssertNil(s.code)
        XCTAssertNil(s.hello(Message("hello", v: 1, name: "Phone", code: code), fingerprint: "a", now: now))
        XCTAssertEqual(s.hello(Message("hello", v: 1, name: "Other", code: code), fingerprint: "b", now: now), "bad_code")
        try s.refresh(now: now)
        XCTAssertNil(s.hello(Message("hello", v: 1, name: "Other", code: s.code), fingerprint: "b", now: now))
        XCTAssertEqual(s.peer?.fingerprint, "b")
        s.forget(); try s.refresh(now: now)
        XCTAssertEqual(s.hello(Message("hello", v: 1, name: "P", code: s.code), fingerprint: "a", now: now.addingTimeInterval(300)), "bad_code")
        try s.refresh(now: now)
        for _ in 0..<5 { XCTAssertEqual(s.hello(Message("hello", v: 1, name: "P", code: "wrong"), fingerprint: "a", now: now), "bad_code") }
        XCTAssertNil(s.code)
    }
}

final class Snapshot: @unchecked Sendable {
    let lock = NSLock()
    var uri: String?
    var error: String?
    func update(_ status: ServerStatus) { lock.withLock { error = status.error; if let uri = status.uri { self.uri = uri } } }
    func diagnostic() -> String { lock.withLock { error ?? "No listener diagnostic" } }
    func get() -> String? { lock.withLock { uri } }
}
private final class ReadDeadline: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = true
    func finish() -> Bool { lock.withLock { let value = pending; pending = false; return value } }
}
final class Client: @unchecked Sendable {
    let connection: NWConnection
    let queue = DispatchQueue(label: "wasla.test.client")
    init(identity: Identity, uri: PairingURI) {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity.identity)!)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            let cert = (SecTrustCopyCertificateChain(t) as? [SecCertificate])?.first
            complete(cert.map { Identity.fingerprint($0) == uri.fingerprint } ?? false)
        }, queue)
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: uri.port)!, using: NWParameters(tls: tls))
    }
    func start() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: self?.connection.stateUpdateHandler = nil; c.resume()
                case .failed(let error), .waiting(let error): self?.connection.stateUpdateHandler = nil; print("TLS client state error: \(error)"); c.resume(throwing: error)
                default: break
                }
            }; connection.start(queue: queue)
        }
    }
    func read(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { c in
            let deadline = ReadDeadline()
            queue.asyncAfter(deadline: .now() + 10) { if deadline.finish() { self.connection.cancel() } }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                _ = deadline.finish()
                if let error { c.resume(throwing: error) }
                else if let data, data.count == count { c.resume(returning: data) }
                else { c.resume(throwing: WireError.invalid) }
            }
        }
    }
    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in if let error { c.resume(throwing: error) } else { c.resume() } })
        }
    }
    func send(_ message: Message) async throws { try await write(Framing.encode(message)) }
    func message() async throws -> Message {
        let count = try Framing.length(await read(4))
        return try Framing.decode(await read(count))
    }
    func exchange(_ message: Message) async throws -> Message {
        try await send(message); return try await self.message()
    }

}
extension CoreTests {
    func testMutualTLS() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = Snapshot()
        let server = try Server(directory: directory.appendingPathComponent("server"), loopbackQR: true, update: snapshot.update)
        server.start(); defer { server.stop() }
        var uri: PairingURI?
        for _ in 0..<100 { if let string = snapshot.get() { uri = try PairingURI(string); break }; try await Task.sleep(for: .milliseconds(100)) }
        let qr = try XCTUnwrap(uri, "Listener failed to become ready: " + snapshot.diagnostic())
        let identity = try Identity(directory: directory.appendingPathComponent("phone"))
        let first = Client(identity: identity, uri: qr); defer { first.connection.cancel() }
        try await first.start()
        let reply1 = try await first.exchange(Message("hello", v: 1, name: "Galaxy", code: qr.code))
        XCTAssertEqual(reply1.type, "welcome")
        let second = Client(identity: identity, uri: qr); defer { second.connection.cancel() }
        try await second.start()
        let reply2 = try await second.exchange(Message("hello", v: 1, name: "Galaxy"))
        XCTAssertEqual(reply2.type, "welcome")
        let reply3 = try await second.exchange(Message("ping"))
        XCTAssertEqual(reply3.type, "pong")
        let unknown = Client(identity: try Identity(directory: directory.appendingPathComponent("unknown")), uri: qr); defer { unknown.connection.cancel() }
        try await unknown.start()
        let reply4 = try await unknown.exchange(Message("hello", v: 1, name: "Unknown"))
        XCTAssertEqual(reply4.reason, "not_paired")
    }
}

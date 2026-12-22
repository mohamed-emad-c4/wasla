import XCTest
import Foundation
@testable import WaslaCore

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [PhoneEvent] = []
    func add(_ event: PhoneEvent) { lock.withLock { all.append(event) } }
    func get() -> [PhoneEvent] { lock.withLock { all } }
}

extension Client {
    func send(json: String) async throws {
        let frame = try Framing.wrap(Data(json.utf8))
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in if let error { c.resume(throwing: error) } else { c.resume() } })
        }
    }
    func receive() async throws -> NotificationWire {
        let count = try Framing.length(await read(4))
        return try JSONDecoder().decode(NotificationWire.self, from: await read(count))
    }
}

final class NotificationTests: XCTestCase {
    private func post(_ key: String, text: String = "hi", quiet: Bool = false) -> NotificationWire {
        NotificationWire(type: "notif_post", key: key, pkg: "chat", app: "Chat", title: "Sara", text: text, time: 1, canReply: true, quiet: quiet)
    }

    func testReplayDoesNotShowTwice() {
        var state = NotificationState()
        XCTAssertEqual(state.receive(post("a")).events.count, 1)
        XCTAssertTrue(state.receive(post("a", quiet: true)).events.isEmpty)
        XCTAssertEqual(state.receive(post("a", text: "new", quiet: true)).events.count, 1)
        // The same words sent again are a new message.
        XCTAssertEqual(state.receive(post("a", text: "new")).events.count, 1)
    }

    func testIconGoesWithItsApp() {
        var state = NotificationState()
        XCTAssertTrue(state.receive(NotificationWire(type: "notif_icon", pkg: "chat", icon: "AQID")).events.isEmpty)
        guard case .show(let n) = state.receive(post("a")).events.first else { return XCTFail("Nothing shown") }
        XCTAssertEqual(n.icon, Data([1, 2, 3]))
        _ = state.reset()
        guard case .show(let later) = state.receive(post("b")).events.first else { return XCTFail("Nothing shown") }
        XCTAssertNil(later.icon)
    }

    func testOfflineDismissWaitsForSync() {
        var state = NotificationState()
        XCTAssertNil(state.dismiss("a", connected: false))
        XCTAssertNil(state.dismiss("b", connected: false))
        let result = state.receive(NotificationWire(type: "notif_sync", keys: ["a", "c"]))
        XCTAssertEqual(result.events, [.keep(["a", "c"])])
        XCTAssertEqual(result.replies, [NotificationWire(type: "notif_dismiss", key: "a")])
        XCTAssertTrue(state.receive(NotificationWire(type: "notif_sync", keys: ["b"])).replies.isEmpty)
    }

    func testReply() {
        var state = NotificationState()
        _ = state.receive(post("a"))
        XCTAssertNil(state.reply("a", text: "yo", connected: false).message)
        let long = String(repeating: "a", count: 3999) + "😀"
        XCTAssertEqual(state.reply("a", text: long, connected: true).message?.text?.utf16.count, 3999)
        let failed = state.receive(NotificationWire(type: "notif_reply_result", key: "a", id: "x", ok: false))
        guard case .replyFailed(let n?) = failed.events.first else { return XCTFail("No failure event") }
        XCTAssertEqual(n.app, "Chat")
    }

    func testOverTLS() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-notif-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = Snapshot(), events = Events()
        let server = try Server(directory: directory.appendingPathComponent("server"), loopbackQR: true, update: snapshot.update)
        server.onNotification { events.add($0) }
        server.start(); defer { server.stop() }
        var uri: PairingURI?
        for _ in 0..<100 { if let string = snapshot.get() { uri = try PairingURI(string); break }; try await Task.sleep(for: .milliseconds(100)) }
        let qr = try XCTUnwrap(uri, snapshot.diagnostic())
        let phone = Client(identity: try Identity(directory: directory.appendingPathComponent("phone")), uri: qr); defer { phone.connection.cancel() }
        try await phone.start()
        let welcome = try await phone.exchange(Message("hello", v: 1, name: "Galaxy", code: qr.code))
        XCTAssertEqual(welcome.type, "welcome")
        try await phone.send(json: #"{"type":"notif_post","key":"0|chat|1","pkg":"chat","app":"Chat","title":"سارة","text":"أهلا","time":5,"canReply":true,"quiet":false}"#)
        for _ in 0..<50 where events.get().isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        guard case .show(let shown) = events.get().first else { return XCTFail("Nothing shown") }
        XCTAssertEqual(shown.text, "أهلا")
        server.replyNotification(shown.key, text: "تمام")
        let reply = try await phone.receive()
        XCTAssertEqual(reply.type, "notif_reply"); XCTAssertEqual(reply.text, "تمام")
        server.dismissNotification(shown.key)
        let dismiss = try await phone.receive()
        XCTAssertEqual(dismiss, NotificationWire(type: "notif_dismiss", key: shown.key))
    }
}

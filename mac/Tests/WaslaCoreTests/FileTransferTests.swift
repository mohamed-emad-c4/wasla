import XCTest
import Foundation
import CryptoKit
import Network
@testable import WaslaCore

extension CoreTests {
    func testFileFixtures() throws {
        let f = try fixtures()
        for object in f["fileMessages"] as! [[String: Any]] {
            let bytes = try JSONSerialization.data(withJSONObject: object)
            let decoded = try Framing.decode(bytes)
            let encoded = try Framing.encode(decoded).dropFirst(4)
            XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(encoded)) as? NSDictionary, object as NSDictionary)
        }
        for pair in f["fileNames"] as! [[String]] { XCTAssertEqual(FileNames.sanitize(pair[0]), pair[1]) }
        XCTAssertLessThanOrEqual(FileNames.sanitize(String(repeating: "ص", count: 300) + ".png").utf8.count, 200)
    }
    func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    func eventually(_ check: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 { if check() { return }; try await Task.sleep(for: .milliseconds(25)) }
        XCTFail("Timed out waiting for transfer state", file: file, line: line); throw WireError.invalid
    }
    func testOfflineQueueAndPartialCleanup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-queue-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("transfers")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appendingPathComponent(UUID().uuidString.lowercased() + ".part")
        try Data([1]).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-8 * 86400)], ofItemAtPath: old.path)
        let fresh = folder.appendingPathComponent(UUID().uuidString.lowercased() + ".part")
        try Data([2]).write(to: fresh)
        let files = try FileTransfers(directory: root, downloads: root.appendingPathComponent("downloads"), update: { _ in }, control: { _ in })
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        let source = root.appendingPathComponent("source"); try Data([3]).write(to: source)
        files.enqueue([root, source])
        try await eventually { files.transfers.count == 2 }
        XCTAssertEqual(files.transfers[0].state, .failed(reason: "Directories are not supported"))
        XCTAssertEqual(files.transfers[1].state, .queued)
        files.cancel(files.transfers[1].id)
        try await eventually { files.transfers[1].state == .cancelled }
        files.forget()
        try await eventually { !FileManager.default.fileExists(atPath: fresh.path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
    func testFileTransfersMutualTLS() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-files-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let downloads = root.appendingPathComponent("downloads"), snapshot = Snapshot()
        let server = try Server(directory: root.appendingPathComponent("server"), loopbackQR: true, downloads: downloads, update: snapshot.update)
        server.start(); defer { server.stop() }
        for _ in 0..<100 { if snapshot.get() != nil { break }; try await Task.sleep(for: .milliseconds(100)) }
        let qr = try PairingURI(XCTUnwrap(snapshot.get(), "Listener failed: " + snapshot.diagnostic()))
        let identity = try Identity(directory: root.appendingPathComponent("phone"))
        var control = Client(identity: identity, uri: qr); defer { control.connection.cancel() }
        try await control.start()
        let welcome = try await control.exchange(Message("hello", v: 1, name: "Phone", code: qr.code))
        XCTAssertEqual(welcome.type, "welcome")
        func client() async throws -> Client { let c = Client(identity: identity, uri: qr); try await c.start(); return c }
        let bytes = Data((0..<(3 * 1024 * 1024 + 19)).map { _ in UInt8.random(in: 0...255) })
        let id = UUID().uuidString.lowercased()
        let offer = Message("file_offer", name: "../../unsafe.bin", id: id, size: Int64(bytes.count), sha256: digest(bytes))
        let incoming = try await client()
        let accepted = try await incoming.exchange(offer)
        XCTAssertEqual(accepted.offset, 0)
        // Leave the transfer open while proving control traffic remains independent.
        try await incoming.write(bytes.prefix(128 * 1024))
        let response1 = try await control.exchange(Message("ping")).type
        XCTAssertEqual(response1, "pong")
        try await eventually { (server.transfers.first { $0.id == id }?.done ?? 0) > 0 }
        incoming.connection.cancel()
        try await eventually { server.transfers.first(where: { $0.id == id })?.state == .queued }
        let resumed = try await client(); defer { resumed.connection.cancel() }
        let resume = try await resumed.exchange(offer)
        let offset = try XCTUnwrap(resume.offset)
        XCTAssertGreaterThan(offset, 0); XCTAssertLessThan(offset, Int64(bytes.count))
        let partial = root.appendingPathComponent("server/transfers/" + id + ".part")
        let mode = try FileManager.default.attributesOfItem(atPath: partial.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        try await resumed.write(bytes.dropFirst(Int(offset)))
        let received = try await resumed.message()
        XCTAssertEqual(received.type, "file_done"); XCTAssertEqual(received.name, "unsafe.bin")
        XCTAssertEqual(digest(try Data(contentsOf: downloads.appendingPathComponent("unsafe.bin"))), digest(bytes))
        let repeated = try await client(); defer { repeated.connection.cancel() }
        let response2 = try await repeated.exchange(offer).type
        XCTAssertEqual(response2, "file_done")
        XCTAssertEqual(server.transfers.first { $0.id == id }?.finalPath?.deletingLastPathComponent().standardizedFileURL.path, downloads.standardizedFileURL.path)

        // Empty files and existing names use the same verification/publication path.
        let emptyID = UUID().uuidString.lowercased()
        let empty = try await client(); defer { empty.connection.cancel() }
        let emptyOffer = Message("file_offer", name: "unsafe.bin", id: emptyID, size: 0, sha256: digest(Data()))
        let response3 = try await empty.exchange(emptyOffer).type
        XCTAssertEqual(response3, "file_accept")
        let response4 = try await empty.message().name
        XCTAssertEqual(response4, "unsafe (1).bin")
        XCTAssertEqual(try Data(contentsOf: downloads.appendingPathComponent("unsafe (1).bin")).count, 0)

        let badID = UUID().uuidString.lowercased()
        let bad = try await client(); defer { bad.connection.cancel() }
        let response5 = try await bad.exchange(Message("file_offer", name: "bad.bin", id: badID, size: 1, sha256: digest(Data()))).type
        XCTAssertEqual(response5, "file_accept")
        try await bad.write(Data([1]))
        let response6 = try await bad.message().reason
        XCTAssertEqual(response6, "hash_mismatch")
        XCTAssertFalse(FileManager.default.fileExists(atPath: downloads.appendingPathComponent("bad.bin").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("server/transfers/" + badID + ".part").path))

        let nestedID = UUID().uuidString.lowercased()
        let nested = try await client(); defer { nested.connection.cancel() }
        let nestedAccept = try await nested.exchange(Message("file_offer", name: "empty.txt", id: nestedID, size: 0, sha256: digest(Data()), dir: " .Photos /a:b"))
        XCTAssertEqual(nestedAccept.type, "file_accept")
        let nestedDone = try await nested.message()
        XCTAssertEqual(nestedDone.type, "file_done")
        XCTAssertTrue(FileManager.default.fileExists(atPath: downloads.appendingPathComponent("Photos/ab/empty.txt").path))

        let unknown = Client(identity: try Identity(directory: root.appendingPathComponent("unknown")), uri: qr)
        defer { unknown.connection.cancel() }; try await unknown.start()
        do { _ = try await unknown.exchange(emptyOffer); XCTFail("Unpaired data connection accepted") } catch { }
        let response7 = try await control.exchange(Message("ping")).type
        XCTAssertEqual(response7, "pong")

        let outgoing = root.appendingPathComponent("outgoing.bin"); try bytes.write(to: outgoing)
        server.send(urls: [outgoing], toFolder: "Photos")
        let outOffer = try await control.message()
        XCTAssertEqual(outOffer.dir, "Photos")
        XCTAssertEqual(outOffer.type, "file_offer"); XCTAssertEqual(outOffer.sha256, digest(bytes))
        let sender = try await client(); defer { sender.connection.cancel() }
        let outID = try XCTUnwrap(outOffer.id)
        let response8 = try await sender.exchange(Message("file_get", id: outID, offset: 0)).type
        XCTAssertEqual(response8, "file_data")
        // Interrupt the sender, reconnect control, and resume the same outgoing id.
        var result = try await sender.read(128 * 1024)
        sender.connection.cancel()
        try await eventually { server.transfers.first { $0.id == outID }?.state == .queued }
        control.connection.cancel()
        control = try await client()
        let reconnected = try await control.exchange(Message("hello", v: 1, name: "Phone"))
        XCTAssertEqual(reconnected.type, "welcome")
        let reoffer = try await control.message()
        XCTAssertEqual(reoffer, outOffer)
        let sender2 = try await client(); defer { sender2.connection.cancel() }
        let resumedData = try await sender2.exchange(Message("file_get", id: outID, offset: Int64(result.count)))
        XCTAssertEqual(resumedData.type, "file_data"); XCTAssertEqual(resumedData.offset, Int64(result.count))
        while result.count < bytes.count { result.append(try await sender2.read(min(65536, bytes.count - result.count))) }
        XCTAssertEqual(digest(result), digest(bytes))
        try await sender2.send(Message("file_done", name: "outgoing.bin", id: outID))
        try await eventually { server.transfers.first { $0.id == outID }?.state == .done }
        let response9 = try await control.exchange(Message("ping")).type
        XCTAssertEqual(response9, "pong")

        let zero = root.appendingPathComponent("zero"); try Data().write(to: zero)
        server.send(urls: [zero])
        let zeroOffer = try await control.message(), zeroClient = try await client()
        defer { zeroClient.connection.cancel() }
        XCTAssertEqual(zeroOffer.size, 0)
        let response10 = try await zeroClient.exchange(Message("file_get", id: zeroOffer.id, offset: 0)).type
        XCTAssertEqual(response10, "file_data")
        try await zeroClient.send(Message("file_done", name: "zero", id: zeroOffer.id))
        try await eventually { server.transfers.first { $0.id == zeroOffer.id }?.state == .done }

        let changed = root.appendingPathComponent("changed.bin"); try bytes.write(to: changed)
        server.send(urls: [changed])
        let changedOffer = try await control.message()
        try Data([1, 2, 3]).write(to: changed)
        let changedClient = try await client(); defer { changedClient.connection.cancel() }
        let changedReply = try await changedClient.exchange(Message("file_get", id: changedOffer.id, offset: 0))
        XCTAssertEqual(changedReply.reason, "changed")
        try await eventually { server.transfers.first { $0.id == changedOffer.id }?.state == .failed(reason: "changed") }

        let cancelID = UUID().uuidString.lowercased(), cancelClient = try await client()
        defer { cancelClient.connection.cancel() }
        _ = try await cancelClient.exchange(Message("file_offer", name: "cancel.bin", id: cancelID, size: Int64(bytes.count), sha256: digest(bytes)))
        try await cancelClient.write(bytes.prefix(65536))
        try await control.send(Message("file_cancel", id: cancelID))
        try await eventually { server.transfers.first { $0.id == cancelID }?.state == .cancelled }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("server/transfers/" + cancelID + ".part").path))

        server.send(urls: [root])
        try await eventually { server.transfers.contains { $0.name == root.lastPathComponent && $0.state == .failed(reason: "Directories are not supported") } }
        server.send(urls: [outgoing, zero])
        let pending = try await control.message()
        server.forget()
        try await eventually { server.transfers.first { $0.id == pending.id }?.state == .cancelled && !server.transfers.contains { $0.state == .queued || $0.state == .active } }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("server/transfers").path), [])
    }
    func testQueueSurvivesRestartAndHistoryIsKept() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-restart-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("waiting.bin"); try Data([1, 2, 3]).write(to: source)
        func open() throws -> FileTransfers {
            try FileTransfers(directory: root, downloads: root.appendingPathComponent("downloads"), update: { _ in }, control: { _ in })
        }
        let first = try open()
        first.enqueue([source], dir: "Documents")
        try await eventually { first.transfers.count == 1 }
        let id = first.transfers[0].id
        let second = try open()
        try await eventually { second.transfers.count == 1 }
        XCTAssertEqual(second.transfers[0].id, id)
        XCTAssertEqual(second.transfers[0].state, .queued)
        second.cancel(id)
        try await eventually { second.transfers[0].state == .cancelled }
        let third = try open()
        XCTAssertTrue(third.transfers.isEmpty)
        let saved = try JSONDecoder().decode([TransferRecord].self, from: Data(contentsOf: root.appendingPathComponent("history.json")))
        XCTAssertEqual(saved.map(\.id), [id])
        XCTAssertEqual(saved.first?.outcome, "cancelled")
    }
    func testAskingAgainReplacesADeadConnection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-stale-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let downloads = root.appendingPathComponent("downloads"), snapshot = Snapshot()
        let server = try Server(directory: root.appendingPathComponent("server"), loopbackQR: true, downloads: downloads, update: snapshot.update)
        server.start(); defer { server.stop() }
        for _ in 0..<100 { if snapshot.get() != nil { break }; try await Task.sleep(for: .milliseconds(100)) }
        let qr = try PairingURI(XCTUnwrap(snapshot.get(), "Listener failed: " + snapshot.diagnostic()))
        let identity = try Identity(directory: root.appendingPathComponent("phone"))
        let control = Client(identity: identity, uri: qr); defer { control.connection.cancel() }
        try await control.start()
        _ = try await control.exchange(Message("hello", v: 1, name: "Phone", code: qr.code))
        let bytes = Data((0..<(1024 * 1024)).map { _ in UInt8.random(in: 0...255) })
        let id = UUID().uuidString.lowercased()
        let offer = Message("file_offer", name: "stale.bin", id: id, size: Int64(bytes.count), sha256: digest(bytes))
        let first = Client(identity: identity, uri: qr); defer { first.connection.cancel() }
        try await first.start()
        _ = try await first.exchange(offer)
        try await first.write(bytes.prefix(200_000))
        try await eventually { (server.transfers.first { $0.id == id }?.done ?? 0) > 0 }
        // The first connection is never closed, as when the phone's Wi-Fi drops.
        let second = Client(identity: identity, uri: qr); defer { second.connection.cancel() }
        try await second.start()
        let resumed = try await second.exchange(offer)
        XCTAssertEqual(resumed.type, "file_accept")
        let offset = try XCTUnwrap(resumed.offset)
        XCTAssertGreaterThan(offset, 0)
        try await second.write(bytes.dropFirst(Int(offset)))
        let done = try await second.message()
        XCTAssertEqual(done.type, "file_done")
        XCTAssertEqual(digest(try Data(contentsOf: downloads.appendingPathComponent("stale.bin"))), digest(bytes))
    }
}

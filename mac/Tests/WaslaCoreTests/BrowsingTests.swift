import XCTest
import Foundation
import Darwin
@testable import WaslaCore

private final class ResultBox<T>: @unchecked Sendable {
    var values: [Result<T, BrowseError>] = []
    func add(_ value: Result<T, BrowseError>) { values.append(value) }
}
final class BrowsingTests: XCTestCase {
    func testListingReassemblyAndBounds() throws {
        var state = BrowseState(); let box = ResultBox<FileListing>()
        let request = state.list("Photos", completion: box.add)!
        let entries = [BrowseWire.Entry(name: "", dir: false, size: 0, time: 0), .init(name: "..", dir: true, size: 0, time: 0), .init(name: "a/b", dir: false, size: 0, time: 0), .init(name: "a\0b", dir: false, size: 0, time: 0)]
        state.receive(BrowseWire(type: "fs_entries", req: "unknown", entries: [], more: false))
        state.receive(BrowseWire(type: "fs_entries", req: request.req, entries: entries, more: true))
        XCTAssertTrue(box.values.isEmpty)
        state.receive(BrowseWire(type: "fs_entries", req: request.req, entries: (0..<5001).map { .init(name: "\($0)", dir: false, size: 2, time: 1000) }, more: false))
        let listing = try box.values.first!.get()
        XCTAssertEqual(listing.path, "Photos"); XCTAssertEqual(listing.entries.count, 5000)
        XCTAssertEqual(listing.entries[0].modified, Date(timeIntervalSince1970: 1)); XCTAssertTrue(listing.truncated)
        state.receive(BrowseWire(type: "fs_entries", req: request.req, entries: [], more: false))
        XCTAssertEqual(box.values.count, 1)
    }
    func testErrorsTimeoutDisconnect() {
        for error in BrowseError.allCases where error != .timeout && error != .notConnected {
            var state = BrowseState(); let box = ResultBox<FileListing>()
            let req = state.list("", completion: box.add)!
            state.receive(BrowseWire(type: "fs_error", req: req.req, reason: error.rawValue))
            XCTAssertEqual(try? box.values.first!.get(), nil)
            if case .failure(let received) = box.values[0] { XCTAssertEqual(received, error) }
        }
        var state = BrowseState(); let box = ResultBox<FileListing>()
        _ = state.list("", completion: box.add); state.tick(Date().addingTimeInterval(21))
        _ = state.list("", completion: box.add); state.disconnect()
        XCTAssertEqual(box.values.count, 2)
        if case .failure(let e) = box.values[0] { XCTAssertEqual(e, .timeout) }
        if case .failure(let e) = box.values[1] { XCTAssertEqual(e, .notConnected) }
    }
    func testDownloadSplitting() throws {
        var state = BrowseState(); let box = ResultBox<Int>()
        let frames = state.download(Array(repeating: String(repeating: "a", count: 4000), count: 40), completion: box.add)
        XCTAssertGreaterThan(frames.count, 1)
        for frame in frames {
            XCTAssertLessThanOrEqual(try JSONEncoder().encode(frame).count, 65536)
            state.receive(BrowseWire(type: "fs_queued", req: frame.req, count: 3))
        }
        XCTAssertEqual(try box.values.first!.get(), frames.count * 3)
    }
    func testFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fd = try FileNames.openFolder(root, dir: " .hidden /a:b")
        close(fd)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("hidden/ab").path))
        XCTAssertThrowsError(try FileNames.openFolder(root, dir: "a/../escape"))
        XCTAssertThrowsError(try FileNames.openFolder(root, dir: "."))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: URL(fileURLWithPath: "/private/tmp"))
        XCTAssertThrowsError(try FileNames.openFolder(root, dir: "link/escape"))
    }
    func testOfferDirRoundtripAndNotificationList() throws {
        let offer = Message("file_offer", name: "file", dir: "Photos")
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(offer)).dir, "Photos")
        var state = NotificationState()
        for (key, time) in [("old", Int64(1)), ("new", Int64(2))] {
            _ = state.receive(NotificationWire(type: "notif_post", key: key, pkg: "pkg", app: "App", title: "Title", text: "Text", time: time))
        }
        XCTAssertEqual(state.list.map(\.id), ["new", "old"])
        _ = state.dismiss("new", connected: false); XCTAssertEqual(state.list.map(\.key), ["old"])
        _ = state.receive(NotificationWire(type: "notif_sync", keys: [])); XCTAssertTrue(state.list.isEmpty)
        _ = state.reset(); XCTAssertTrue(state.list.isEmpty)
    }
}

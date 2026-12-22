import XCTest
import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import WaslaCore

/// The phone, as an edit sees it: one file.
private final class FakePhone: EditBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var content: Data
    private var failNext = false
    private(set) var copies: [String: Data] = [:]
    init(_ content: Data) { self.content = content }
    var file: Data { lock.withLock { content } }
    func change(_ data: Data) { lock.withLock { content = data } }
    func breakNextSave() { lock.withLock { failNext = true } }
    private struct Stream: DiskStream {
        let data: Data
        var length: Int64 { Int64(data.count) }
        private final class Once: @unchecked Sendable { var done = false }
        private let once = Once()
        init(_ data: Data) { self.data = data }
        func next() async throws -> Data? { if once.done { return nil }; once.done = true; return data.isEmpty ? nil : data }
        func close() {}
    }
    func read(_ path: String, offset: Int64, length: Int64) async throws -> any DiskStream { Stream(file) }
    private func take(_ path: String, _ data: Data, base: String) throws -> (path: String, conflict: Bool) {
        try lock.withLock {
            if failNext { failNext = false; throw DiskError("notConnected") }
            let probe = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try content.write(to: probe); defer { try? FileManager.default.removeItem(at: probe) }
            if try EditStore.hash(probe).sha256 == base { content = data; return (path, false) }
            copies[path + " (edited on Mac)"] = data
            return (path + " (edited on Mac)", true)
        }
    }
    func replace(_ path: String, from file: URL, size: Int64, sha256: String, base: String) async throws -> (path: String, conflict: Bool) {
        let data = try Data(contentsOf: file)
        XCTAssertEqual(Int64(data.count), size)
        return try take(path, data, base: base)
    }
}

final class PhoneEditTests: XCTestCase {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-edit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func testLostConnectionKeepsTheWorkAndAChangedFileKeepsBoth() async throws {
        let root = try temporary(); defer { try? FileManager.default.removeItem(at: root) }
        let phone = FakePhone(Data("one".utf8)), store = EditStore(directory: root)
        let edit = try await store.open("Documents/note.txt", peer: "A16", from: phone)
        let unchanged = try await store.save(edit.id, to: phone)
        XCTAssertEqual(unchanged, .unchanged)

        try Data("two".utf8).write(to: store.file(edit))
        phone.breakNextSave()
        do { _ = try await store.save(edit.id, to: phone); XCTFail("The save should fail") } catch { }
        XCTAssertEqual(phone.file, Data("one".utf8))
        // A new store is the app after a restart: the unsaved work is still there, and opening does not overwrite it.
        let reopened = EditStore(directory: root)
        let again = try await reopened.open("Documents/note.txt", peer: "A16", from: phone)
        XCTAssertEqual(again.id, edit.id)
        XCTAssertEqual(try Data(contentsOf: reopened.file(again)), Data("two".utf8))
        let saved = try await reopened.save(edit.id, to: phone)
        XCTAssertEqual(saved, .saved)
        XCTAssertEqual(phone.file, Data("two".utf8))

        try Data("three".utf8).write(to: reopened.file(again))
        phone.change(Data("changed on the phone".utf8))
        let conflict = try await reopened.save(edit.id, to: phone)
        XCTAssertEqual(conflict, .conflict(path: "Documents/note.txt (edited on Mac)"))
        XCTAssertEqual(phone.file, Data("changed on the phone".utf8))
        XCTAssertEqual(phone.copies["Documents/note.txt (edited on Mac)"], Data("three".utf8))
        let current = await reopened.current(edit.id)
        XCTAssertEqual(current?.path, "Documents/note.txt (edited on Mac)")
        await reopened.close(edit.id)
        let left = await reopened.list()
        XCTAssertTrue(left.isEmpty)
    }
}

final class PhonebookTests: XCTestCase {
    func testDialRefusesCodes() {
        XCTAssertEqual(Dial.number("+20 100 123-4567"), "+201001234567")
        XCTAssertNil(Dial.number("*21*123#"))
        XCTAssertNil(Dial.number("hello"))
        XCTAssertNil(Dial.number(""))
    }
    func testQuickRepliesAreTrimmedAndUnique() {
        XCTAssertEqual(QuickReplies.clean([" Yes ", "", "Yes", "No"]), ["Yes", "No"])
    }
    func testScheduledListArrivesInFrames() throws {
        func wire(_ json: String) throws -> ScheduledWire { try JSONDecoder().decode(ScheduledWire.self, from: Data(json.utf8)) }
        var list = ScheduledList()
        list.receive(try wire(#"{"type":"sched_state","items":[{"id":"a","to":"1","name":"","text":"x","at":5,"state":"pending"}],"more":true}"#))
        XCTAssertTrue(list.items.isEmpty)
        list.receive(try wire(#"{"type":"sched_state","items":[{"id":"b","to":"1","name":"N","text":"y","at":6,"state":"missed"}],"more":false}"#))
        XCTAssertEqual(list.items.map(\.id), ["a", "b"])
        // The answer to a request carries no items and leaves the list alone.
        list.receive(try wire(#"{"type":"sched_state","req":"r","error":"bad_time"}"#))
        XCTAssertEqual(list.items.count, 2)
    }
    func testCallsAndContactsDecode() throws {
        let calls = try JSONDecoder().decode(CallsWire.self, from: Data(#"{"type":"calls","req":"r","items":[{"id":1,"number":"100","name":"","type":"missed","time":2,"duration":0}],"more":false}"#.utf8))
        XCTAssertEqual(calls.items?.first?.title, "100")
        XCTAssertEqual(calls.items?.first?.missed, true)
        let contacts = try JSONDecoder().decode(ContactsWire.self, from: Data(#"{"type":"contacts","req":"r","items":[{"id":7,"name":"سارة","numbers":[{"number":"0100","label":"Mobile"}]}],"more":false}"#.utf8))
        XCTAssertEqual(contacts.items?.first?.numbers.first?.label, "Mobile")
    }
    func testPhotosAreConvertedIntoCopies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-photo-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 3000, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let original = root.appendingPathComponent("wide.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(original as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let before = try Data(contentsOf: original)
        func width(_ url: URL) throws -> Int {
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            return try XCTUnwrap((CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int)
        }
        let small = try PhotoConvert.prepare(original, size: .small, in: root.appendingPathComponent("out"))
        XCTAssertEqual(small.lastPathComponent, "wide.jpg")
        XCTAssertEqual(try width(small), 2048)
        let full = try PhotoConvert.prepare(original, size: .jpeg, in: root.appendingPathComponent("out"))
        XCTAssertEqual(try width(full), 3000)
        XCTAssertEqual(try PhotoConvert.prepare(original, size: .original, in: root), original)
        let text = root.appendingPathComponent("a.txt"); try Data([1]).write(to: text)
        XCTAssertEqual(try PhotoConvert.prepare(text, size: .small, in: root), text)
        XCTAssertEqual(try Data(contentsOf: original), before)
    }
}

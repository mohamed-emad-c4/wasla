import XCTest
@testable import WaslaCore

final class ClipboardTests: XCTestCase {
    func testOnlySendableTextMakesAMessage() throws {
        XCTAssertNil(ClipboardWire(""))
        XCTAssertNil(ClipboardWire(String(repeating: "a", count: 16_001)))
        // Every control character takes six bytes in JSON, so this is short but too big.
        XCTAssertNil(ClipboardWire(String(repeating: "\u{1}", count: 12_000)))
        let wire = try XCTUnwrap(ClipboardWire("مرحبا\nhello"))
        let back = try JSONDecoder().decode(ClipboardWire.self, from: JSONEncoder().encode(wire))
        XCTAssertEqual(back, wire)
        XCTAssertEqual(back.type, "clip_set")
    }
}

import XCTest
@testable import WaslaCore

final class LinkTests: XCTestCase {
    func testOnlyWebLinks() {
        XCTAssertEqual(LinkWire("  https://example.com/a?b=1 \n")?.url, "https://example.com/a?b=1")
        XCTAssertNotNil(LinkWire.webURL("http://192.168.1.1"))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "smb://host/share", "https://", "hello", "https://a.com b"] { XCTAssertNil(LinkWire(bad), bad) }
    }
}

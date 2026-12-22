import XCTest
@testable import WaslaCore

final class PhotoPagesTests: XCTestCase {
    func item(_ id: Int64) -> PhotoItem { PhotoItem(id: id, path: "DCIM/\(id).jpg", size: 1, time: id * 1000) }
    func reply(_ req: String, _ ids: [Int64], more: Bool) -> PhotoListWire { PhotoListWire(req: req, items: ids.map(item), more: more) }
    func testWalksThePages() {
        var pages = PhotoPages()
        XCTAssertNil(pages.restart("a").before)
        XCTAssertNil(pages.next(), "one page at a time")
        XCTAssertFalse(pages.receive(reply("old", [9], more: true)))
        XCTAssertTrue(pages.receive(reply("a", [9, 8], more: true)))
        let next = pages.next()
        XCTAssertEqual([next?.before, next?.beforeId], [8000, 8])
        XCTAssertTrue(pages.receive(reply("a", [8, 7], more: false)))
        XCTAssertEqual(pages.items.map(\.id), [9, 8, 7])
        XCTAssertNil(pages.next())
    }
    func testAPageWithNothingNewEndsTheList() {
        var pages = PhotoPages(); _ = pages.restart("a")
        _ = pages.receive(reply("a", [2], more: true)); _ = pages.next()
        _ = pages.receive(reply("a", [2], more: true))
        XCTAssertFalse(pages.more)
    }
    func testThumbnailsAreLimitedAndNewestFirst() {
        var queue = ThumbQueue(limit: 2)
        XCTAssertEqual(queue.want(1), [1]); XCTAssertEqual(queue.want(2), [2])
        XCTAssertEqual(queue.want(3), []); XCTAssertEqual(queue.want(4), []); XCTAssertEqual(queue.want(1), [])
        XCTAssertEqual(queue.received(1), [4])
        XCTAssertEqual(queue.received(2), [3])
        XCTAssertEqual(queue.received(3), [])
    }
}

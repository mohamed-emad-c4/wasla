import XCTest
@testable import WaslaCore

final class LiveTimerTests: XCTestCase {
    func testAsksAtTheEndThenTurnsOffUnlessExtended() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var timer = LiveTimer(end: now.addingTimeInterval(LiveTimer.start))
        XCTAssertEqual(timer.check(now.addingTimeInterval(59)), .none)
        XCTAssertEqual(timer.check(now.addingTimeInterval(60)), .ask)
        XCTAssertEqual(timer.check(now.addingTimeInterval(89)), .none)
        XCTAssertEqual(timer.check(now.addingTimeInterval(90)), .off)
        // Long past the end, as after sleep: it still asks before turning off.
        var slept = LiveTimer(end: now)
        XCTAssertEqual(slept.check(now.addingTimeInterval(3600)), .ask)
        XCTAssertEqual(slept.left(now.addingTimeInterval(3600)), LiveTimer.grace)
    }
    func testChosenTimeAndCountdownText() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 12 * 3600)
        XCTAssertEqual(LiveTimer.next(hour: 13, minute: 30, after: noon, calendar: calendar), noon.addingTimeInterval(5400))
        // A time already past means tomorrow, which is too far.
        XCTAssertNil(LiveTimer.next(hour: 11, minute: 0, after: noon, calendar: calendar))
        XCTAssertEqual([45, 725, 5400, 0.2].map(LiveTimer.text), ["0:45", "12:05", "1:30:00", "0:01"])
    }
}

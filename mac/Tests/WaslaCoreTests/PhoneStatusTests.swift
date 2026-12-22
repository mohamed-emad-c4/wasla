import XCTest
@testable import WaslaCore

final class PhoneStatusTests: XCTestCase {
    func testAlertResets() {
        var alert = LowBatteryAlert()
        XCTAssertTrue(alert.update(battery: 15, charging: false))
        XCTAssertFalse(alert.update(battery: 10, charging: false))
        XCTAssertFalse(alert.update(battery: 10, charging: true))
        XCTAssertTrue(alert.update(battery: 10, charging: false))
        XCTAssertFalse(alert.update(battery: 16, charging: false))
        XCTAssertTrue(alert.update(battery: 15, charging: false))
    }
    func testMessages() throws {
        let status = try JSONDecoder().decode(PhoneStatusMessage.self, from: Data(#"{"battery":15,"charging":false}"#.utf8))
        XCTAssertEqual(status.battery, 15)
        XCTAssertFalse(status.charging)
        XCTAssertThrowsError(try JSONDecoder().decode(PhoneStatusMessage.self, from: Data(#"{"battery":101,"charging":false}"#.utf8)))
        XCTAssertTrue(try JSONDecoder().decode(RingStateMessage.self, from: Data(#"{"ringing":true}"#.utf8)).ringing)
        let encoded = try JSONEncoder().encode(RingCommand(ringing: false))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: encoded) as? [String: String])?["type"], "ring_start")
    }
}

import XCTest
@testable import WaslaCore

final class SmsTests: XCTestCase {
    func testOnlyRealNumbersWithTextCanBeSent() {
        XCTAssertTrue(SmsText.canSend(to: "+20 100 123-4567", text: "hi"))
        XCTAssertFalse(SmsText.canSend(to: "Vodafone", text: "hi"))
        XCTAssertFalse(SmsText.canSend(to: "01001234567", text: ""))
        XCTAssertFalse(SmsText.canSend(to: "01001234567", text: String(repeating: "a", count: 1601)))
    }
    func testThreadListDecodesAndKeepsNumericIds() throws {
        let data = Data(#"{"type":"sms_thread_list","req":"r","items":[{"thread":7,"address":"+201","name":"","snippet":"s","time":5,"unread":2}],"more":false}"#.utf8)
        let list = try JSONDecoder().decode(SmsThreadsWire.self, from: data)
        XCTAssertEqual(list.items?.first?.title, "+201")
        XCTAssertEqual(list.items?.first?.id, 7)
    }
}

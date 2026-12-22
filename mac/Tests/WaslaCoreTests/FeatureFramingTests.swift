import XCTest
@testable import WaslaCore

final class FeatureFramingTests: XCTestCase {
    /// Feature messages use field names freely: a numeric `id` must not close the connection.
    func testFeatureFieldsDoNotHaveToMatchCoreFields() throws {
        for json in [#"{"type":"photo_thumbnail","req":"r","id":1000000123,"data":""}"#, #"{"type":"something_new","size":"big","name":7}"#] {
            XCTAssertNoThrow(try Framing.decode(Data(json.utf8)), json)
        }
    }
    func testCoreMessagesStayStrict() {
        for json in [#"{"type":"file_offer","id":5}"#, #"{"type":"hello","v":"1","name":"x"}"#, #"{"id":1}"#] {
            XCTAssertThrowsError(try Framing.decode(Data(json.utf8)), json)
        }
    }
}

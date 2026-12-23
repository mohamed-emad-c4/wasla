import Testing
import Foundation
@testable import WaslaCore

@Test func oneTimeCodeAcceptsDigitsOnlyAndOnce() {
    var filter = CodeFilter()
    let start = Date()
    func take(_ code: String, after: TimeInterval = 0) -> Bool { filter.accept(OneTimeCode(code: code, from: "Bank"), now: start.addingTimeInterval(after)) }
    let first = take("482913"), twin = take("482913", after: 2), other = take("1234"), later = take("482913", after: 700)
    #expect(first && !twin && other && later)
    for bad in ["123", "123456789", "12a4", "١٢٣٤", ""] { #expect(!OneTimeCode(code: bad, from: "x").valid) }
}

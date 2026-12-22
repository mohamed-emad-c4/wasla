import XCTest
@testable import WaslaCore

final class AppIconsTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-icons-" + UUID().uuidString)
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testAsksInBatchesAndKeepsAnswersOnDisk() {
        var icons = AppIcons(folder: folder)
        let packages = (0..<45).map { "com.example.app\($0)" }
        icons.want(packages, all: false)
        let first = icons.nextBatch()
        XCTAssertEqual(first, Array(packages.prefix(20)))
        XCTAssertEqual(icons.nextBatch(), [])
        for pkg in first { _ = icons.receive(pkg: pkg, icon: png.base64EncodedString()) }
        XCTAssertEqual(icons.nextBatch().count, 20)
        XCTAssertEqual(AppIcons(folder: folder).cached(first[0]), png)
        icons.want(packages, all: false)
        XCTAssertEqual(icons.nextBatch().first, packages[20])
        icons.want(packages, all: true)
        XCTAssertEqual(icons.nextBatch().first, packages[0])
    }

    func testRefusesWhatWasNotAskedForOrIsNotAPicture() {
        var icons = AppIcons(folder: folder)
        icons.want(["com.example.a", "com.example.b", "../../escape", "a/b"], all: false)
        XCTAssertEqual(icons.nextBatch(), ["com.example.a", "com.example.b"])
        XCTAssertNil(icons.receive(pkg: "com.example.c", icon: png.base64EncodedString()))
        XCTAssertNil(icons.receive(pkg: "com.example.a", icon: Data("hello".utf8).base64EncodedString()))
        XCTAssertNil(icons.receive(pkg: "com.example.b", icon: ""))
        XCTAssertNil(icons.cached("com.example.a"))
    }
}

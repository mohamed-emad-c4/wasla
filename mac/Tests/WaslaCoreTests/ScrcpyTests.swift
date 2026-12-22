import XCTest
import CoreMedia
import VideoToolbox
@testable import WaslaCore

final class ScrcpyTests: XCTestCase {
    func testMessagesHaveTheirFixedSizes() {
        XCTAssertEqual(Scrcpy.touch(action: 0, x: 1, y: 2, width: 3, height: 4).count, 32)
        XCTAssertEqual(Scrcpy.key(down: true, code: 66).count, 14)
        XCTAssertEqual(Scrcpy.scroll(x: 1, y: 2, width: 3, height: 4, horizontal: 0, vertical: -16).count, 21)
        XCTAssertEqual([UInt8](Scrcpy.startApp("a.b")), [16, 3, 97, 46, 98])
        XCTAssertEqual(Scrcpy.paste("ab").count, 16)
    }
    func testHeaders() {
        XCTAssertEqual(Scrcpy.header(Data([0x80, 0, 0, 0, 0, 0, 4, 56, 0, 0, 7, 128])), .size(width: 1080, height: 1920))
        XCTAssertEqual(Scrcpy.header(Data([0x40, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 9])), .packet(config: true, time: 0, length: 9))
        XCTAssertEqual(Scrcpy.header(Data([0x20, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 2])), .packet(config: false, time: 256, length: 2))
        XCTAssertNil(Scrcpy.header(Data(count: 12)))
    }
    func testNalUnitsSplitOnBothStartCodes() {
        XCTAssertEqual(H264Samples.units(Data([0, 0, 0, 1, 0x67, 5, 0, 0, 1, 0x68, 6])), [Data([0x67, 5]), Data([0x68, 6])])
    }
    func testAppList() {
        let output = "[server] List of apps:\n * Camera                         com.sec.android.app.camera\n - Ana Vodafone                   com.emeint.android.myservices\n * Live Transcribe & Sound Notifications\n                                  com.google.audio.scribe\n"
        let apps = Scrcpy.apps(output)
        XCTAssertEqual(apps.map(\.package), ["com.sec.android.app.camera", "com.emeint.android.myservices", "com.google.audio.scribe"])
        XCTAssertEqual(apps.map(\.name), ["Camera", "Ana Vodafone", "Live Transcribe & Sound Notifications"])
        XCTAssertEqual(apps.map(\.system), [true, false, true])
    }
    /// Against a real phone: an empty virtual display, so nothing of the owner's is captured.
    /// Set WASLA_SCRCPY_SERIAL and WASLA_ADB to run.
    func testRealPhoneStreamDecodes() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let serial = environment["WASLA_SCRCPY_SERIAL"], let adb = environment["WASLA_ADB"] else { throw XCTSkip("No phone given") }
        let server = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../vendor/scrcpy/scrcpy-server").standardizedFileURL
        let session = ScrcpySession(adb: adb, serial: serial, server: server, source: .app(package: ""))
        let decoded = expectation(description: "a decoded frame")
        decoded.assertForOverFulfill = false
        session.onSize = { print("SIZE \($0)x\($1)") }
        session.onVideo = { sample in
            var decoder: VTDecompressionSession?
            guard VTDecompressionSessionCreate(allocator: nil, formatDescription: CMSampleBufferGetFormatDescription(sample)!, decoderSpecification: nil,
                imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &decoder) == noErr, let decoder else { return }
            VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
                if status == noErr, let image { print("DECODED \(CVPixelBufferGetWidth(image))x\(CVPixelBufferGetHeight(image))"); decoded.fulfill() }
            }
            VTDecompressionSessionWaitForAsynchronousFrames(decoder)
        }
        try session.start()
        defer { session.stop() }
        wait(for: [decoded], timeout: 20)
    }
}

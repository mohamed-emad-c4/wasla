import XCTest
@testable import WaslaCore

final class AdbTests: XCTestCase {
    let mdns = "List of discovered mdns services\nadb-ABC-x\t_adb-tls-connect._tcp\t192.168.1.20:34161\nadb-DEF-y\t_adb-tls-connect._tcp\t192.168.1.200:40000\n"
    func testPicksThePhoneByAddress() {
        let services = Adb.services(mdns)
        XCTAssertEqual(services.map(\.address), ["192.168.1.20:34161", "192.168.1.200:40000"])
        let devices = Adb.devices("List of devices attached\nadb-DEF-y._adb-tls-connect._tcp\tdevice\nadb-ABC-x._adb-tls-connect._tcp\tdevice\n")
        XCTAssertEqual(Adb.serial(host: "192.168.1.20", devices: devices, services: services), "adb-ABC-x._adb-tls-connect._tcp")
        XCTAssertEqual(Adb.serial(host: "192.168.1.200", devices: ["192.168.1.200:5555"], services: []), "192.168.1.200:5555")
    }
    func testIgnoresOtherAndUnauthorizedDevices() {
        XCTAssertEqual(Adb.devices("List of devices attached\nXYZ\tunauthorized\n"), [])
        XCTAssertNil(Adb.serial(host: "192.168.1.2", devices: ["192.168.1.20:5555"], services: Adb.services(mdns)))
    }
}

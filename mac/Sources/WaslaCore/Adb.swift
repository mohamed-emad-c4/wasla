import Foundation

/// Reading `adb` output to pick the paired phone among whatever adb can see.
public enum Adb {
    public struct Service: Equatable, Sendable { public let name, address: String }
    /// Lines of `adb mdns services` for wireless debugging.
    public static func services(_ output: String) -> [Service] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 3, parts[1].hasPrefix("_adb-tls-connect._tcp") else { return nil }
            return Service(name: parts[0], address: parts[2])
        }
    }
    /// Serials of usable devices in `adb devices` output.
    public static func devices(_ output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t").map(String.init)
            return parts.count == 2 && parts[1].trimmingCharacters(in: .whitespaces) == "device" ? parts[0] : nil
        }
    }
    /// The connected serial that belongs to the phone at `host`.
    public static func serial(host: String, devices: [String], services: [Service]) -> String? {
        if let direct = devices.first(where: { $0.hasPrefix(host + ":") }) { return direct }
        let names = services.filter { $0.address.hasPrefix(host + ":") }.map(\.name)
        return devices.first { device in names.contains { device.hasPrefix($0 + ".") } }
    }
}

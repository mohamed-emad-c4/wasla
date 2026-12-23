import Foundation

/// The wire protocol of scrcpy-server 5.2, which runs on the phone and streams video, audio and input.
public enum Scrcpy {
    public static let version = "5.2"
    public static let devicePath = "/data/local/tmp/wasla-scrcpy-server.jar"
    public static let h264: UInt32 = 0x68323634
    public static let rawAudio: UInt32 = 0x00726177

    public enum Source: Equatable, Sendable {
        case screen
        /// An app on a display of its own, so the phone's screen stays as it is.
        case app(package: String)
        case camera(front: Bool)
        /// Sound only, in a run of its own, so it works with or without the camera.
        case microphone
    }

    /// Arguments of `adb` that start the server.
    public static func serverArguments(_ source: Source, scid: UInt32) -> [String] {
        var options = ["scid=" + String(format: "%08x", scid), "log_level=info", "tunnel_forward=true", "video_codec=h264"]
        switch source {
        case .screen: options += ["audio=false", "max_size=1920", "stay_awake=true"]
        case .app: options += ["audio=false", "new_display=1080x1920/360", "vd_destroy_content=false"]
        case let .camera(front):
            options += ["video_source=camera", "camera_facing=" + (front ? "front" : "back"), "camera_size=1280x720", "video_bit_rate=2000000", "control=false", "audio=false"]
        case .microphone: options += ["video=false", "audio_source=mic", "audio_codec=raw", "control=false"]
        }
        return ["shell", "CLASSPATH=" + devicePath, "app_process", "/", "com.genymobile.scrcpy.Server", version] + options
    }

    public static func hasVideo(_ source: Source) -> Bool { source != .microphone }
    public static func hasAudio(_ source: Source) -> Bool { source == .microphone }
    public static func hasControl(_ source: Source) -> Bool { switch source { case .screen, .app: true; case .camera, .microphone: false } }

    public enum Header: Equatable, Sendable {
        case size(width: Int, height: Int)
        case packet(config: Bool, time: Int64, length: Int)
    }
    /// The 12 bytes before every packet.
    public static func header(_ bytes: Data) -> Header? {
        guard bytes.count == 12 else { return nil }
        let b = [UInt8](bytes)
        func word(_ at: Int) -> UInt32 { b[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        if b[0] & 0x80 != 0 {
            let width = Int(word(4)), height = Int(word(8))
            return width > 0 && height > 0 && width <= 16384 && height <= 16384 ? .size(width: width, height: height) : nil
        }
        let high = UInt64(word(0)) << 32 | UInt64(word(4))
        let length = Int(word(8))
        guard length > 0, length <= 64 << 20 else { return nil }
        return .packet(config: high & (1 << 62) != 0, time: Int64(high & ((1 << 61) - 1)), length: length)
    }

    // MARK: control messages

    private static func be<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.bigEndian, Array.init) }

    public static func key(down: Bool, code: Int32, meta: Int32 = 0) -> Data {
        Data([0, down ? 0 : 1] + be(code) + be(Int32(0)) + be(meta))
    }
    /// `action`: 0 down, 1 up, 2 move. The size is that of the video the point was taken from.
    public static func touch(action: UInt8, x: Int32, y: Int32, width: UInt16, height: UInt16) -> Data {
        var bytes: [UInt8] = [2, action]
        bytes += be(Int64(-2)); bytes += be(x); bytes += be(y); bytes += be(width); bytes += be(height)
        bytes += be(UInt16(action == 1 ? 0 : 0xffff)); bytes += be(Int32(0)); bytes += be(Int32(0))
        return Data(bytes)
    }
    public static func scroll(x: Int32, y: Int32, width: UInt16, height: UInt16, horizontal: Double, vertical: Double) -> Data {
        func fixed(_ value: Double) -> Int16 { Int16(max(-32768, min(32767, (value / 16 * 32768).rounded()))) }
        var bytes: [UInt8] = [3]
        bytes += be(x); bytes += be(y); bytes += be(width); bytes += be(height)
        bytes += be(fixed(horizontal)); bytes += be(fixed(vertical)); bytes += be(Int32(0))
        return Data(bytes)
    }
    public static func back(down: Bool) -> Data { Data([4, down ? 0 : 1]) }
    /// Puts the text on the phone's clipboard and pastes it, which works for every language.
    public static func paste(_ text: String) -> Data {
        let utf8 = Array(text.utf8.prefix(100_000))
        return Data([9] + be(UInt64(0)) + [1] + be(UInt32(utf8.count)) + utf8)
    }
    public static func startApp(_ package: String) -> Data {
        let utf8 = Array(package.utf8.prefix(255))
        return Data([16, UInt8(utf8.count)] + utf8)
    }

    public struct App: Equatable, Sendable, Identifiable {
        public let name, package: String
        public let system: Bool
        public var id: String { package }
    }
    /// Lines of `list_apps=true`: " * Name   package" (system) or " - Name   package"; a long name wraps.
    public static func apps(_ output: String) -> [App] {
        var result: [App] = [], pending: (name: String, system: Bool)?
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            var rest = line
            if line.hasPrefix(" * ") || line.hasPrefix(" - ") {
                rest = String(line.dropFirst(3)); pending = (rest.trimmingCharacters(in: .whitespaces), line.hasPrefix(" * "))
            }
            guard let item = pending else { continue }
            let words = rest.split(separator: " ")
            guard let last = words.last, last.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+/) != nil else { continue }
            var name = item.name
            if name.hasSuffix(String(last)) { name = String(name.dropLast(last.count)).trimmingCharacters(in: .whitespaces) }
            result.append(App(name: name.isEmpty ? String(last) : name, package: String(last), system: item.system))
            pending = nil
        }
        return result
    }
}

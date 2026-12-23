import Foundation
import os
import Darwin
import CoreMedia

public struct ScrcpyError: Error, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// A blocking TCP connection to the port `adb` forwards to the phone.
private final class Socket: @unchecked Sendable {
    private let handle: Int32
    private let lock = NSLock()
    private var closed = false
    init?(port: UInt16) {
        handle = socket(AF_INET, SOCK_STREAM, 0)
        guard handle >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let status = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if status != 0 { Darwin.close(handle); return nil }
    }
    func read(_ count: Int) -> Data? {
        var data = Data(count: count)
        let ok = data.withUnsafeMutableBytes { buffer -> Bool in
            var done = 0
            while done < count {
                let n = Darwin.read(handle, buffer.baseAddress! + done, count - done)
                if n <= 0 { return false }
                done += n
            }
            return true
        }
        return ok ? data : nil
    }
    func write(_ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var done = 0
            while done < buffer.count {
                let n = Darwin.write(handle, buffer.baseAddress! + done, buffer.count - done)
                if n <= 0 { return false }
                done += n
            }
            return true
        }
    }
    /// Wakes the readers. The descriptor itself lives as long as this object, so it is never reused under one.
    func close() { lock.withLock { if !closed { closed = true; shutdown(handle, SHUT_RDWR) } } }
    deinit { Darwin.close(handle) }
}

/// One run of the server on the phone. Set the handlers, then `start` off the main thread.
public final class ScrcpySession: @unchecked Sendable {
    public var onVideo: (@Sendable (CMSampleBuffer) -> Void)?
    public var onSize: (@Sendable (Int, Int) -> Void)?
    /// 48 kHz, stereo, 16-bit little-endian.
    public var onAudio: (@Sendable (Data) -> Void)?
    public var onEnd: (@Sendable (String) -> Void)?

    private let adb: String, serial: String, server: URL
    public let source: Scrcpy.Source
    private let lock = NSLock()
    private var process: Process?
    private var sockets: [Socket] = []
    private var control: Socket?
    private var port: UInt16 = 0
    private var stopped = false
    private let writer = DispatchQueue(label: "dev.wasla.scrcpy.control")
    private let log = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-scrcpy-" + UUID().uuidString + ".log")

    public init(adb: String, serial: String, server: URL, source: Scrcpy.Source) {
        self.adb = adb; self.serial = serial; self.server = server; self.source = source
    }

    /// The output of one adb command.
    public static func adbRun(_ adb: String, _ arguments: [String], timeout: TimeInterval = 20) -> (status: Int32, output: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: adb); p.arguments = arguments
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-adb-" + UUID().uuidString)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return (-1, "") }
        p.standardOutput = handle; p.standardError = handle
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let kill = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        p.waitUntilExit(); kill.cancel()
        return (p.terminationStatus, (try? String(contentsOf: file, encoding: .utf8)) ?? "")
    }

    private func push() throws {
        guard Self.adbRun(adb, ["-s", serial, "push", server.path, Scrcpy.devicePath]).status == 0 else { throw ScrcpyError("Could not reach the phone over Wireless debugging.") }
    }

    /// The installed apps. Takes a few seconds: the phone reads every app's name.
    public static func apps(adb: String, serial: String, server: URL) throws -> [Scrcpy.App] {
        let session = ScrcpySession(adb: adb, serial: serial, server: server, source: .screen)
        try session.push()
        let result = adbRun(adb, ["-s", serial, "shell", "CLASSPATH=" + Scrcpy.devicePath, "app_process", "/", "com.genymobile.scrcpy.Server", Scrcpy.version, "list_apps=true"], timeout: 90)
        let apps = Scrcpy.apps(result.output)
        guard !apps.isEmpty else { throw ScrcpyError("The phone did not list its apps.") }
        return apps
    }

    public func start() throws {
        do { try connect() } catch { stop(); throw error }
    }
    private func connect() throws {
        try push()
        let scid = UInt32.random(in: 1..<0x7fff_ffff)
        let forward = Self.adbRun(adb, ["-s", serial, "forward", "tcp:0", "localabstract:scrcpy_" + String(format: "%08x", scid)])
        guard forward.status == 0, let number = UInt16(forward.output.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw ScrcpyError("adb could not open a tunnel to the phone.") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: adb)
        p.arguments = ["-s", serial] + Scrcpy.serverArguments(source, scid: scid)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        p.standardOutput = output; p.standardError = output
        try p.run()
        try lock.withLock { guard !stopped else { p.terminate(); throw ScrcpyError("Closed.") }; process = p; port = number }

        // adb accepts before the server listens and then hangs up, so a byte from the server is what counts.
        var first: Socket?
        for _ in 0..<60 {
            if let socket = Socket(port: number), socket.read(1) != nil { first = socket; break }
            if !p.isRunning { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard let main = first else { throw ScrcpyError(failure()) }
        try keep(main)
        var audio: Socket?, input: Socket?
        // The first socket carries the video, or the sound when there is no video.
        if Scrcpy.hasAudio(source) {
            if Scrcpy.hasVideo(source) { guard let socket = Socket(port: number) else { throw ScrcpyError(failure()) }; try keep(socket); audio = socket }
            else { audio = main }
        }
        if Scrcpy.hasControl(source) { guard let socket = Socket(port: number) else { throw ScrcpyError(failure()) }; try keep(socket); input = socket }
        guard main.read(64) != nil else { throw ScrcpyError(failure()) }
        if Scrcpy.hasVideo(source) { guard let codec = main.read(4), codec.reduce(0, { $0 << 8 | UInt32($1) }) == Scrcpy.h264 else { throw ScrcpyError(failure()) } }
        lock.withLock { control = input }
        if Scrcpy.hasVideo(source) { Thread.detachNewThread { [self] in readVideo(main) } }
        if let audio { Thread.detachNewThread { [self] in readAudio(audio) } }
        if let input {
            // The phone may send its clipboard here; it has to be read so the server is never blocked.
            Thread.detachNewThread { while input.read(1) != nil {} }
        }
        if case let .app(package) = source { send(Scrcpy.startApp(package)) }
    }
    private func keep(_ socket: Socket) throws {
        try lock.withLock { guard !stopped else { socket.close(); throw ScrcpyError("Closed.") }; sockets.append(socket) }
    }
    /// The server's own words when it could not start.
    private func failure() -> String {
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let line = text.split(whereSeparator: \.isNewline).last { $0.contains("ERROR") }
        return line.map { "The phone could not start this: " + $0.replacingOccurrences(of: "[server] ERROR: ", with: "") } ?? "The phone could not start this."
    }

    private func readVideo(_ socket: Socket) {
        var decoder = H264Samples()
        while let bytes = socket.read(12), let header = Scrcpy.header(bytes) {
            switch header {
            case let .size(width, height): onSize?(width, height)
            case let .packet(config, time, length):
                guard let payload = socket.read(length) else { return end() }
                if config { decoder.configure(payload) }
                else if let sample = decoder.sample(payload, time: time) { onVideo?(sample) }
            }
        }
        end()
    }
    private func readAudio(_ socket: Socket) {
        // With no video, the end of the sound is the end of the session.
        defer { if !Scrcpy.hasVideo(source) { end() } }
        let log = Logger(subsystem: "dev.wasla.mac", category: "audio")
        guard let codec = socket.read(4) else { log.notice("the phone closed the sound stream"); return }
        let id = codec.reduce(0, { $0 << 8 | UInt32($1) })
        guard id == Scrcpy.rawAudio else { log.notice("the phone sends no sound, code \(id, privacy: .public)"); return }
        log.notice("sound stream started")
        while let bytes = socket.read(12), case let .packet(config, _, length)? = Scrcpy.header(bytes), let payload = socket.read(length) {
            if !config { onAudio?(payload) }
        }
    }
    private func end() {
        let wasRunning = lock.withLock { !stopped }
        if wasRunning { let reason = failure(); stop(); onEnd?(reason) }
    }

    public func send(_ message: Data) {
        guard let control = lock.withLock({ control }) else { return }
        writer.async { _ = control.write(message) }
    }

    public func stop() {
        let (running, open, number): (Process?, [Socket], UInt16) = lock.withLock {
            guard !stopped else { return (nil, [], 0) }
            stopped = true
            defer { sockets = []; control = nil }
            return (process, sockets, port)
        }
        open.forEach { $0.close() }
        running?.terminate()
        if number > 0 { _ = Self.adbRun(adb, ["-s", serial, "forward", "--remove", "tcp:\(number)"], timeout: 5) }
        try? FileManager.default.removeItem(at: log)
    }
}

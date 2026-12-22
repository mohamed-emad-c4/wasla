import SwiftUI
import WaslaCore

/// Opens the phone's screen with scrcpy in its own window, over Android's wireless debugging.
@MainActor @Observable final class ScreenMirror {
    private(set) var busy = false
    private(set) var running = false
    private(set) var message = ""
    private(set) var needsPairing = false
    private let server: Server
    private var process: Process?
    init(server: Server) { self.server = server }

    static func tool(_ name: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var folders = ["/opt/homebrew/bin", "/usr/local/bin", home + "/Library/Application Support/Wasla/scrcpy"]
        // The SDK's adb wins over the one shipped with scrcpy: two versions would keep restarting each other's server.
        if name == "adb" { folders.insert(home + "/Library/Android/sdk/platform-tools", at: 2) }
        return folders.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    func show() {
        guard !busy, !running else { return }
        guard let scrcpy = Self.tool("scrcpy") else { message = "scrcpy is not installed. Run: brew install scrcpy"; return }
        guard let adb = Self.tool("adb") else { message = "adb is not installed. Run: brew install --cask android-platform-tools"; return }
        busy = true; message = "Looking for the phone…"
        server.phoneHost { [weak self] host in Task { @MainActor in
            guard let self else { return }
            guard let host else { self.busy = false; self.message = "Phone is not connected."; return }
            let serial = await Self.connect(adb: adb, host: host)
            self.busy = false
            guard let serial else {
                self.needsPairing = true
                self.message = "Turn on Wireless debugging on the phone (Developer options), then try again. The first time, pair this Mac below."
                return
            }
            self.launch(scrcpy: scrcpy, adb: adb, serial: serial)
        } }
    }
    func stop() { process?.terminate() }
    func pair(address: String, code: String) {
        guard !busy, let adb = Self.tool("adb") else { return }
        busy = true; message = "Pairing…"
        Task {
            let output = await Self.run(adb, ["pair", address.trimmingCharacters(in: .whitespaces), code.trimmingCharacters(in: .whitespaces)])
            busy = false
            if output.contains("Successfully paired") { needsPairing = false; message = "Paired. Choose Show phone screen." }
            else { message = "Pairing failed. Use the address and code shown under “Pair device with pairing code”." }
        }
    }
    private static func connect(adb: String, host: String) async -> String? {
        for attempt in 0..<3 {
            let services = Adb.services(await run(adb, ["mdns", "services"]))
            if let serial = Adb.serial(host: host, devices: Adb.devices(await run(adb, ["devices"])), services: services) { return serial }
            for service in services where service.address.hasPrefix(host + ":") { _ = await run(adb, ["connect", service.address]) }
            // The adb server needs a moment to discover devices right after it starts.
            if attempt < 2 { try? await Task.sleep(for: .seconds(1)) }
        }
        return nil
    }
    private func launch(scrcpy: String, adb: String, serial: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: scrcpy)
        p.arguments = ["--serial", serial, "--window-title", "Wasla phone", "--stay-awake"]
        var environment = ProcessInfo.processInfo.environment
        environment["ADB"] = adb
        p.environment = environment
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-scrcpy.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: log) { p.standardOutput = handle; p.standardError = handle }
        p.terminationHandler = { [weak self] finished in Task { @MainActor in
            self?.running = false; self?.process = nil
            if finished.terminationReason == .exit && finished.terminationStatus != 0 { self?.message = "The screen window closed with an error. Log: \(log.path)" }
        } }
        do { try p.run(); process = p; running = true; message = "" }
        catch { message = error.localizedDescription }
    }
    /// Output of one adb command; gives up after 15 s.
    nonisolated private static func run(_ tool: String, _ arguments: [String]) async -> String {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = arguments
                // A file, not a pipe: the adb server that may start here inherits the output and never closes it.
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("wasla-adb-" + UUID().uuidString)
                FileManager.default.createFile(atPath: file.path, contents: nil)
                defer { try? FileManager.default.removeItem(at: file) }
                guard let handle = try? FileHandle(forWritingTo: file) else { done.resume(returning: ""); return }
                p.standardOutput = handle; p.standardError = handle
                do { try p.run() } catch { done.resume(returning: ""); return }
                let timeout = DispatchWorkItem { p.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timeout)
                p.waitUntilExit(); timeout.cancel()
                done.resume(returning: (try? String(contentsOf: file, encoding: .utf8)) ?? "")
            }
        }
    }
}

struct ScreenCard: View {
    let mirror: ScreenMirror
    let connected: Bool
    @State private var address = ""
    @State private var code = ""
    var body: some View {
        GroupBox("Phone screen") {
            VStack(alignment: .leading) {
                HStack {
                    Button("Show phone screen") { mirror.show() }.disabled(!connected || mirror.busy || mirror.running)
                    if mirror.running { Button("Close") { mirror.stop() } }
                    if mirror.busy { ProgressView().controlSize(.small) }
                }
                if !mirror.message.isEmpty { Text(mirror.message).fixedSize(horizontal: false, vertical: true) }
                if mirror.needsPairing {
                    HStack {
                        TextField("IP address:port", text: $address).frame(width: 180)
                        TextField("Pairing code", text: $code).frame(width: 110)
                        Button("Pair") { mirror.pair(address: address, code: code) }.disabled(address.isEmpty || code.isEmpty || mirror.busy)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

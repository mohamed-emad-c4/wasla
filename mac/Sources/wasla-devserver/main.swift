import Foundation
import WaslaCore
final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private var printed = false
    private var completed = Set<String>()
    func transfers(_ entries: [Transfer]) {
        lock.lock(); defer { lock.unlock() }
        for t in entries where t.state == .done && completed.insert(t.id).inserted {
            if t.direction == .incoming, let path = t.finalPath { emit("RECEIVED " + path.path) }
            else { emit("SENT " + t.name) }
        }
    }
    private var connected: String?
    func receive(_ s: ServerStatus) {
        lock.lock(); defer { lock.unlock() }
        if !printed, let uri = s.uri { emit("URI " + uri); printed = true }
        let next = s.connected ? s.peer : nil
        if next != connected { if let next { emit("CONNECTED " + next.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")) } else { emit("DISCONNECTED") }; connected = next }
    }
    private func emit(_ line: String) { try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8)) }
}
let args = CommandLine.arguments
var directory: URL?, downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
var sends: [URL] = []
var i = 1
var valid = true
while i < args.count {
    guard i + 1 < args.count else { break }
    let value = URL(fileURLWithPath: args[i + 1])
    switch args[i] {
    case "--state-dir": directory = value
    case "--downloads": downloads = value
    case "--send": sends.append(value)
    default: valid = false
    }
    i += 2
}
guard let directory, valid, i == args.count else {
    try? FileHandle.standardError.write(contentsOf: Data("Usage: wasla-devserver --state-dir DIR [--downloads DIR] [--send FILE]...\n".utf8)); exit(2)
}
do {
    let output = Output()
    let server = try Server(directory: directory, loopbackQR: true, downloads: downloads, transferUpdate: output.transfers, update: output.receive)
    server.send(urls: sends)
    server.start(); withExtendedLifetime(server) { dispatchMain() }
} catch { try? FileHandle.standardError.write(contentsOf: Data("Server failed: \(error)\n".utf8)); exit(1) }

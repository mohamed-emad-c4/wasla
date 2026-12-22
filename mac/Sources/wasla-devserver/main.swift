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
    var server: Server?
    var lists: [String] = []
    var gets: [String] = []
    private var requested = false
    private var connected: String?
    func receive(_ s: ServerStatus) {
        lock.lock(); defer { lock.unlock() }
        if !printed, let uri = s.uri { emit("URI " + uri); printed = true }
        if s.connected && !requested, let server {
            requested = true
            for path in lists { server.listFiles(path: path) { result in
                switch result {
                case .success(let listing): self.emit("LIST " + path + " " + (String(data: (try? JSONEncoder().encode(listing)) ?? Data(), encoding: .utf8) ?? "{}"))
                case .failure(let error): self.emit("LIST " + path + " " + error.rawValue)
                }
            } }
            for path in gets { server.download(paths: [path]) { result in
                switch result { case .success(let count): self.emit("QUEUED \(count)"); case .failure(let error): self.emit("QUEUED " + error.rawValue) }
            } }
        }
        let next = s.connected ? s.peer : nil
        if next != connected { if let next { emit("CONNECTED " + next.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")) } else { emit("DISCONNECTED") }; connected = next }
    }
    private func emit(_ line: String) { try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8)) }
}
let args = CommandLine.arguments
var directory: URL?, downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
var sends: [URL] = []
var lists: [String] = [], gets: [String] = []
var targeted: [(String, URL)] = []
var i = 1
var valid = true
while i < args.count {
    guard i + 1 < args.count else { break }
    let value = URL(fileURLWithPath: args[i + 1])
    switch args[i] {
    case "--state-dir": directory = value
    case "--downloads": downloads = value
    case "--send": sends.append(value)
    case "--list": lists.append(args[i + 1])
    case "--get": gets.append(args[i + 1])
    case "--send-to":
        guard i + 2 < args.count else { valid = false; break }
        targeted.append((args[i + 1], URL(fileURLWithPath: args[i + 2]))); i += 1
    default: valid = false
    }
    i += 2
}
guard let directory, valid, i == args.count else {
    try? FileHandle.standardError.write(contentsOf: Data("Usage: wasla-devserver --state-dir DIR [--downloads DIR] [--send FILE] [--list PATH] [--get PATH] [--send-to DIR FILE]...\n".utf8)); exit(2)
}
do {
    let output = Output()
    let server = try Server(directory: directory, loopbackQR: true, downloads: downloads, transferUpdate: output.transfers, update: output.receive)
    output.server = server; output.lists = lists; output.gets = gets
    server.send(urls: sends)
    for (dir, url) in targeted { server.send(urls: [url], toFolder: dir) }
    server.start(); withExtendedLifetime(server) { dispatchMain() }
} catch { try? FileHandle.standardError.write(contentsOf: Data("Server failed: \(error)\n".utf8)); exit(1) }

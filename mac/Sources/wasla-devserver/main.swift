import Foundation
import WaslaCore
final class Output: @unchecked Sendable {
    private var printed = false
    private var connected: String?
    func receive(_ s: ServerStatus) {
        if !printed, let uri = s.uri { emit("URI " + uri); printed = true }
        let next = s.connected ? s.peer : nil
        if next != connected { if let next { emit("CONNECTED " + next.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")) } else { emit("DISCONNECTED") }; connected = next }
    }
    private func emit(_ line: String) { try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8)) }
}
let args = CommandLine.arguments
if args.count != 3 || args[1] != "--state-dir" { try? FileHandle.standardError.write(contentsOf: Data("Usage: wasla-devserver --state-dir DIR\n".utf8)); exit(2) }
do {
    let output = Output()
    let server = try Server(directory: URL(fileURLWithPath: args[2], isDirectory: true), loopbackQR: true, update: output.receive)
    server.start(); withExtendedLifetime(server) { dispatchMain() }
} catch { try? FileHandle.standardError.write(contentsOf: Data("Server failed: \(error)\n".utf8)); exit(1) }

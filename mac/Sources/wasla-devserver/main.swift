import Foundation
import WaslaCore
/// Walks the phone's whole gallery the way the Mac window does, then reports what arrived.
final class GalleryWalk: @unchecked Sendable {
    private let lock = NSLock()
    private var pages = PhotoPages()
    private var queue = ThumbQueue()
    private var thumbnails = Set<Int64>()
    private var count = 0
    private var reported = false
    var server: Server?
    func start() { lock.withLock { server?.sendFeature(pages.restart(UUID().uuidString.lowercased())) } }
    func receive(_ type: String, _ data: Data) {
        lock.lock(); defer { lock.unlock() }
        if type == "photos", let list = try? JSONDecoder().decode(PhotoListWire.self, from: data), pages.receive(list) {
            count += 1
            for item in pages.items where !thumbnails.contains(item.id) { request(queue.want(item.id)) }
            if let next = pages.next() { server?.sendFeature(next) }
        } else if type == "photo_thumbnail", let thumb = try? JSONDecoder().decode(PhotoThumbWire.self, from: data) {
            thumbnails.insert(thumb.id); request(queue.received(thumb.id))
        }
        if !reported && count > 0 && !pages.more && !pages.loading && thumbnails.count == pages.items.count {
            reported = true
            try? FileHandle.standardOutput.write(contentsOf: Data("PHOTOS \(pages.items.count) PAGES \(count) THUMBS \(thumbnails.count)\n".utf8))
        }
    }
    private func request(_ ids: [Int64]) { for id in ids { server?.sendFeature(PhotoRequest(type: "photo_thumb", req: pages.request, id: id)) } }
}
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
var photos = false
var webdav = false
var browserToken: String?
var i = 1
var valid = true
while i < args.count {
    if args[i] == "--photos" { photos = true; i += 1; continue }
    if args[i] == "--webdav" { webdav = true; i += 1; continue }
    guard i + 1 < args.count else { break }
    let value = URL(fileURLWithPath: args[i + 1])
    switch args[i] {
    case "--state-dir": directory = value
    case "--browser-camera": browserToken = args[i + 1]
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
// A test source for the Chrome extension: an H.264 file (Annex B) looped, and a tone. No phone involved.
if let browserToken, let path = ProcessInfo.processInfo.environment["WASLA_H264"] {
    let camera = BrowserCamera(token: browserToken, origins: [ProcessInfo.processInfo.environment["WASLA_ORIGIN"] ?? ""])
    let units = H264Samples.units(try! Data(contentsOf: URL(fileURLWithPath: path)))
    try! camera.start()
    let start = Data([0, 0, 0, 1])
    var config = Data(), frames: [Data] = [], pending = Data()
    for unit in units {
        let type = unit.first! & 0x1f
        if type == 7 || type == 8 { if frames.isEmpty { config += start + unit } }
        else if type == 1 || type == 5 { frames.append(pending + start + unit); pending = Data() }
        else { pending += start + unit }
    }
    print("FRAMES \(frames.count) CODEC \(BrowserCamera.codecName(config) ?? "none")")
    var tone = Data()
    for i in 0..<1600 { let v = Int16(sin(Double(i) * 2 * .pi * 480 / 48000) * 8000).littleEndian; withUnsafeBytes(of: v) { tone.append(contentsOf: $0); tone.append(contentsOf: $0) } }
    while true {
        camera.video(config, config: true)
        for frame in frames { camera.video(frame, config: false); camera.audio(tone); Thread.sleep(forTimeInterval: 1.0 / 30) }
    }
}
guard let directory, valid, i == args.count else {
    try? FileHandle.standardError.write(contentsOf: Data("Usage: wasla-devserver --state-dir DIR [--downloads DIR] [--send FILE] [--list PATH] [--get PATH] [--send-to DIR FILE]... [--photos] [--webdav]\n".utf8)); exit(2)
}
do {
    let output = Output()
    let server = try Server(directory: directory, loopbackQR: true, downloads: downloads, transferUpdate: output.transfers, update: output.receive)
    output.server = server; output.lists = lists; output.gets = gets
    let gallery = GalleryWalk(); gallery.server = server
    if photos {
        server.onFeatureMessage { type, data in
            // The interop phone says when it is ready to answer.
            if type == "status" { gallery.start() } else { gallery.receive(type, data) }
        }
    }
    var dav: WebDAVServer?
    if webdav {
        let disk = WebDAVServer(backend: server); dav = disk
        // The interop phone says when it is ready to answer.
        server.onFeatureMessage { type, _ in
            if type == "status" { Task {
                let url = try await disk.start()
                try FileHandle.standardOutput.write(contentsOf: Data("WEBDAV \(url.absoluteString) \(disk.user) \(disk.password)\n".utf8))
            } }
        }
    }
    server.send(urls: sends)
    for (dir, url) in targeted { server.send(urls: [url], toFolder: dir) }
    server.start(); withExtendedLifetime((server, dav)) { dispatchMain() }
} catch { try? FileHandle.standardError.write(contentsOf: Data("Server failed: \(error)\n".utf8)); exit(1) }

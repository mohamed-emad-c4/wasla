import Foundation

/// The phone apps' icons: kept on disk, and asked for from the phone a batch at a time.
public struct AppIcons {
    public static let batchSize = 20
    private let folder: URL
    private var queue: [String] = []
    private var waiting: Set<String> = []

    public init(folder: URL) { self.folder = folder }

    /// Only a real package name becomes a file name.
    private func file(_ pkg: String) -> URL? {
        guard pkg.count <= 255, pkg.range(of: "^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)*$", options: .regularExpression) != nil else { return nil }
        return folder.appendingPathComponent(pkg + ".png")
    }

    public func cached(_ pkg: String) -> Data? { file(pkg).flatMap { try? Data(contentsOf: $0) } }

    /// Lines up the icons to ask for: those not on disk, or all of them to pick up changed ones.
    public mutating func want(_ packages: [String], all: Bool) {
        waiting = []
        queue = packages.filter { pkg in
            guard let file = file(pkg) else { return false }
            return all || !FileManager.default.fileExists(atPath: file.path)
        }
    }

    /// The names to ask for now; empty while a batch is still arriving.
    public mutating func nextBatch() -> [String] {
        guard waiting.isEmpty else { return [] }
        let batch = Array(queue.prefix(Self.batchSize))
        queue.removeFirst(batch.count)
        waiting = Set(batch)
        return batch
    }

    /// Saves an answer and returns the picture; nil for one that was not asked for or is not a PNG.
    public mutating func receive(pkg: String, icon: String) -> Data? {
        guard waiting.remove(pkg) != nil, let file = file(pkg), icon.utf8.count <= 48_000,
              let data = Data(base64Encoded: icon), data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }

    /// Gives up: the phone went away, or runs a version that does not send icons.
    public mutating func stop() { queue = []; waiting = [] }
}

public struct AppIconsRequest: Codable, Sendable {
    public var type = "app_icons"
    public var pkgs: [String]
    public init(pkgs: [String]) { self.pkgs = pkgs }
}

public struct AppIconWire: Codable, Sendable {
    public var pkg: String
    public var icon: String
}

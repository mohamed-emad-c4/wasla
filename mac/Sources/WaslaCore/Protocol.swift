import Foundation
import Security

public enum WireError: Error { case invalid }
public struct Message: Codable, Sendable, Equatable {
    public var type: String
    public var v: Int?
    public var name: String?
    public var code: String?
    public var id: String?
    public var reason: String?
    public var size: Int64?
    public var sha256: String?
    public var dir: String?
    public var offset: Int64?
    public init(_ type: String, v: Int? = nil, name: String? = nil, code: String? = nil, id: String? = nil, reason: String? = nil, size: Int64? = nil, sha256: String? = nil, offset: Int64? = nil, dir: String? = nil) {
        self.type = type; self.v = v; self.name = name; self.code = code; self.id = id; self.reason = reason; self.size = size; self.sha256 = sha256; self.offset = offset; self.dir = dir
    }
}
public enum Framing {
    public static func length(_ header: Data) throws -> Int {
        guard header.count == 4 else { throw WireError.invalid }
        let n = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...65536).contains(n) else { throw WireError.invalid }; return n
    }
    public static func encode(_ message: Message) throws -> Data { try wrap(JSONEncoder().encode(message)) }
    public static func wrap(_ data: Data) throws -> Data {
        guard (1...65536).contains(data.count) else { throw WireError.invalid }
        let n = UInt32(data.count)
        return Data([UInt8(n >> 24), UInt8((n >> 16) & 255), UInt8((n >> 8) & 255), UInt8(n & 255)]) + data
    }
    private struct Head: Decodable { let type: String }
    /// Only connection and file messages have these typed fields. Every other message is decoded by the
    /// code that owns it, and may use a name like `id` for something else.
    public static func decode(_ data: Data) throws -> Message {
        let type = try JSONDecoder().decode(Head.self, from: data).type
        guard ["hello", "welcome", "reject", "ping", "pong", "unpair"].contains(type) || type.hasPrefix("file_") else { return Message(type) }
        return try JSONDecoder().decode(Message.self, from: data)
    }
}
public struct PairingURI: Sendable, Equatable {
    public var fingerprint: String, hosts: [String], port: UInt16, code: String, id: String, name: String
    public init(fingerprint: String, hosts: [String], port: UInt16, code: String, id: String, name: String) {
        self.fingerprint = fingerprint; self.hosts = hosts; self.port = port; self.code = code; self.id = id; self.name = name
    }
    public var string: String {
        let values = [("v", "1"), ("fp", fingerprint), ("h", hosts.joined(separator: ",")), ("p", String(port)), ("c", code), ("id", id), ("n", name)]
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~,")
        return "wasla://pair?" + values.map { $0.0 + "=" + $0.1.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "&")
    }
    public init(_ string: String) throws {
        guard let u = URLComponents(string: string), u.scheme == "wasla", u.host == "pair", u.path.isEmpty, u.fragment == nil else { throw WireError.invalid }
        var d: [String: String] = [:]
        for q in u.queryItems ?? [] { guard d[q.name] == nil, let value = q.value else { throw WireError.invalid }; d[q.name] = value }
        guard d["v"] == "1", let fp = d["fp"], fp.count == 64, fp.allSatisfy({ "0123456789abcdef".contains($0) }), let h = d["h"], let p = d["p"].flatMap(UInt16.init), p > 0, let c = d["c"], c.count == 22, c.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }), let id = d["id"], UUID(uuidString: id) != nil, let n = d["n"] else { throw WireError.invalid }
        let hosts = h.components(separatedBy: ",")
        guard !hosts.isEmpty, hosts.allSatisfy({ host in let parts = host.components(separatedBy: "."); return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil && !$0.isEmpty } }) else { throw WireError.invalid }
        self.init(fingerprint: fp, hosts: hosts, port: p, code: c, id: id, name: n)
    }
}
public struct Peer: Codable, Sendable, Equatable { public let fingerprint: String; public let name: String }
public struct PairingState: Sendable {
    public private(set) var peer: Peer?
    public private(set) var code: String?
    public private(set) var expires = Date.distantPast
    private var failures = 0
    public init(peer: Peer? = nil) { self.peer = peer }
    public mutating func refresh(now: Date = Date()) throws {
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw WireError.invalid }
        code = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        expires = now.addingTimeInterval(300); failures = 0
    }
    public mutating func hello(_ m: Message, fingerprint: String, now: Date = Date()) -> String? {
        guard m.type == "hello", m.v == 1 else { return "bad_version" }
        guard let name = m.name else { return "bad_version" }
        if let supplied = m.code, let code, now < expires, supplied == code {
            peer = Peer(fingerprint: fingerprint, name: name); self.code = nil; return nil
        }
        if peer?.fingerprint == fingerprint { return nil }
        if m.code != nil { failures += 1; if failures >= 5 { code = nil }; return "bad_code" }
        return "not_paired"
    }
    public mutating func forget() { peer = nil; code = nil }
}

import Foundation
import Security
import CryptoKit

public struct Identity: @unchecked Sendable {
    public let identity: SecIdentity
    public let fingerprint: String
    public let id: String
    public let directory: URL
    public static func fingerprint(_ certificate: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02x", $0) }.joined()
    }
    public init(directory: URL) throws {
        self.directory = directory
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let p12 = directory.appendingPathComponent("identity.p12")
        if !fm.fileExists(atPath: p12.path) {
            let key = directory.appendingPathComponent("key.pem"), cert = directory.appendingPathComponent("cert.pem")
            defer { try? fm.removeItem(at: key); try? fm.removeItem(at: cert) }
            func run(_ arguments: [String]) throws {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl"); p.arguments = arguments
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                try p.run(); p.waitUntilExit(); guard p.terminationStatus == 0 else { throw WireError.invalid }
            }
            for url in [key, cert, p12] {
                guard fm.createFile(atPath: url.path, contents: Data(), attributes: [.posixPermissions: 0o600]) else { throw WireError.invalid }
            }
            // The enclosing directory is private even while openssl creates its output.
            try run(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key.path, "-out", cert.path, "-days", "36500", "-subj", "/CN=Wasla"])
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key.path)
            try run(["pkcs12", "-export", "-inkey", key.path, "-in", cert.path, "-out", p12.path, "-passout", "pass:Wasla-local-identity"])
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p12.path)
        var items: CFArray?
        let status = SecPKCS12Import(try Data(contentsOf: p12) as CFData, [kSecImportExportPassphrase as String: "Wasla-local-identity", kSecImportToMemoryOnly as String: true] as CFDictionary, &items)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        guard let first = (items as? [[String: Any]])?.first, let value = first[kSecImportItemIdentity as String] else { throw WireError.invalid }
        identity = value as! SecIdentity
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else { throw WireError.invalid }
        fingerprint = Self.fingerprint(certificate)
        let idURL = directory.appendingPathComponent("id")
        if fm.fileExists(atPath: idURL.path) {
            id = try String(contentsOf: idURL, encoding: .utf8)
            guard UUID(uuidString: id) != nil else { throw WireError.invalid }
        } else { id = UUID().uuidString.lowercased(); try Data(id.utf8).write(to: idURL, options: .atomic) }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: idURL.path)
    }
    public static var defaultDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wasla") }
}

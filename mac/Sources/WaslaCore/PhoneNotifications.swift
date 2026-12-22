import Foundation

public struct PhoneNotification: Sendable, Equatable, Identifiable {
    public var id: String { key }
    public let key, pkg, app, title, text: String
    public let time: Int64
    public let canReply: Bool
    /// Show without a banner or a sound.
    public let quiet: Bool
    /** PNG of the app's icon, when the phone has sent one. */
    public var icon: Data? = nil
}

public enum PhoneEvent: Sendable, Equatable {
    case show(PhoneNotification)
    case remove(String)
    /// Remove everything except these keys, including what an earlier run of the app delivered.
    case keep(Set<String>)
    case replyFailed(PhoneNotification?)
}

/// One `notif_*` message, in either direction.
struct NotificationWire: Codable, Equatable {
    var type: String
    var key: String?
    var keys: [String]?
    var pkg: String?
    var app: String?
    var title: String?
    var text: String?
    var time: Int64?
    var canReply: Bool?
    var quiet: Bool?
    var id: String?
    var ok: Bool?
    var icon: String?
}

/// What the Mac knows about the phone's notifications. Kept in memory only.
struct NotificationState {
    private var known: [String: PhoneNotification] = [:]
    private var dismissLater: Set<String> = []
    private var icons: [String: Data] = [:]

    var list: [PhoneNotification] { known.values.sorted { $0.time == $1.time ? $0.key < $1.key : $0.time > $1.time } }

    mutating func receive(_ m: NotificationWire) -> (events: [PhoneEvent], replies: [NotificationWire]) {
        switch m.type {
        case "notif_icon":
            guard let pkg = m.pkg, let encoded = m.icon, encoded.utf8.count <= 48_000, icons.count < 500 || icons[pkg] != nil,
                  let data = Data(base64Encoded: encoded) else { break }
            icons[pkg] = data
        case "notif_post":
            guard let key = m.key, let pkg = m.pkg, let app = m.app, let title = m.title, let text = m.text else { break }
            let n = PhoneNotification(key: key, pkg: pkg, app: app, title: title, text: text, time: m.time ?? 0, canReply: m.canReply ?? false, quiet: m.quiet ?? false, icon: icons[pkg])
            // A replay of what is already shown must not bring it up again.
            if let old = known[key], old.title == title, old.text == text, old.canReply == n.canReply, n.quiet { known[key] = n; break }
            known[key] = n
            return ([.show(n)], [])
        case "notif_removed":
            guard let key = m.key else { break }
            known[key] = nil; dismissLater.remove(key)
            return ([.remove(key)], [])
        case "notif_sync":
            let keys = Set(m.keys ?? [])
            known = known.filter { keys.contains($0.key) }
            let replies = dismissLater.intersection(keys).sorted().map { NotificationWire(type: "notif_dismiss", key: $0) }
            dismissLater = []
            return ([.keep(keys)], replies)
        case "notif_reply_result":
            if m.ok == false { return ([.replyFailed(m.key.flatMap { known[$0] })], []) }
        default: break
        }
        return ([], [])
    }

    mutating func dismiss(_ key: String, connected: Bool) -> NotificationWire? {
        known[key] = nil
        if connected { return NotificationWire(type: "notif_dismiss", key: key) }
        dismissLater.insert(key)
        return nil
    }

    func reply(_ key: String, text: String, connected: Bool) -> (events: [PhoneEvent], message: NotificationWire?) {
        guard connected, !text.isEmpty else { return ([.replyFailed(known[key])], nil) }
        var end = text.utf16.prefix(4000)
        if let last = end.last, UTF16.isLeadSurrogate(last) { end = end.dropLast() }
        return ([], NotificationWire(type: "notif_reply", key: key, text: String(decoding: end, as: UTF16.self), id: UUID().uuidString.lowercased()))
    }

    mutating func reset() -> PhoneEvent { known = [:]; dismissLater = []; icons = [:]; return .keep([]) }
}

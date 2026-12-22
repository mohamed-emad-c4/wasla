import SwiftUI
import AppKit
import NetFS
import WaslaCore

/// The phone's storage as a volume in Finder, served by Wasla itself on this Mac.
@MainActor @Observable final class PhoneDisk {
    private(set) var mounted: URL?
    private(set) var busy = false
    private(set) var message = ""
    private let server: Server
    private var dav: WebDAVServer?
    init(server: Server) { self.server = server }

    func open() {
        if let mounted, FileManager.default.fileExists(atPath: mounted.path) { NSWorkspace.shared.open(mounted); return }
        guard !busy else { return }
        busy = true; message = "Connecting the phone to Finder…"
        Task {
            defer { busy = false }
            do {
                // Fails early, with the reason, when the phone has not allowed file access.
                _ = try await server.list("")
                dav?.stop()
                let dav = WebDAVServer(backend: server); self.dav = dav
                let url = try await dav.start()
                guard let folder = await Self.mount(url, user: dav.user, password: dav.password) else {
                    dav.stop(); message = "macOS could not open the phone as a volume."; return
                }
                mounted = folder; message = ""
                NSWorkspace.shared.open(folder)
            } catch let error as DiskError {
                message = error.reason == "not_allowed" ? "Allow file access in Wasla on your phone." : error.reason == "disabled" ? "File browsing is turned off on your phone." : "Could not reach the phone."
            } catch { message = error.localizedDescription }
        }
    }
    /// A volume whose server is gone makes Finder hang, so it goes when the phone or the app does.
    func eject() {
        if let mounted { unmount(mounted.path, MNT_FORCE) }
        mounted = nil; dav?.stop(); dav = nil
    }
    nonisolated private static func mount(_ url: URL, user: String, password: String) async -> URL? {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let options = NSMutableDictionary(dictionary: [kNAUIOptionKey: kNAUIOptionNoUI])
                var points: Unmanaged<CFArray>?
                let status = NetFSMountURLSync(url as CFURL, nil, user as CFString, password as CFString, options as CFMutableDictionary, nil, &points)
                let path = (points?.takeRetainedValue() as? [String])?.first
                done.resume(returning: status == 0 ? path.map { URL(fileURLWithPath: $0) } : nil)
            }
        }
    }
}

struct DiskCard: View {
    let disk: PhoneDisk
    let connected: Bool
    var body: some View {
        GroupBox("Phone in Finder") {
            VStack(alignment: .leading) {
                Text("Deleted or replaced files move to “Wasla Trash” on the phone.")
                HStack {
                    Button("Open in Finder") { disk.open() }.disabled(!connected || disk.busy)
                    if disk.mounted != nil { Button("Eject") { disk.eject() } }
                    if disk.busy { ProgressView().controlSize(.small) }
                }
                if !disk.message.isEmpty { Text(disk.message) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import ServiceManagement
import WaslaCore
@MainActor @Observable final class Model {
    var status: ServerStatus?
    var error: String?
    var login = SMAppService.mainApp.status == .enabled
    var server: Server?
    var wake: NSObjectProtocol?
    init() {
        do {
            server = try Server { [weak self] status in Task { @MainActor in self?.status = status } }
            server?.start()
            wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.server?.recover() } }
        } catch { self.error = error.localizedDescription }
    }
    func setLogin(_ value: Bool) {
        do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; login = SMAppService.mainApp.status == .enabled }
        catch { self.error = error.localizedDescription }
    }
    func qr(_ uri: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(uri.utf8); f.correctionLevel = "M"
        guard let o = f.outputImage, let cg = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
@main struct WaslaApp: App {
    @State private var model = Model()
    var body: some Scene {
        MenuBarExtra {
            VStack(alignment: .leading, spacing: 12) {
                Text("Wasla").font(.headline)
                if let peer = model.status?.peer {
                    Text(peer)
                    Text(model.status?.connected == true ? "Connected" : "Waiting for phone")
                    Button("Forget phone") { model.server?.forget() }
                } else {
                    if let uri = model.status?.uri, let qr = model.qr(uri) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: qr.size.width * floor(256 / qr.size.width), height: qr.size.height * floor(256 / qr.size.height)).padding(12).background(.white).frame(width: 280, height: 280)
                    } else { ProgressView("Preparing pairing code…") }
                    Text("Open Wasla on your phone and scan this code. Keep both devices on the same Wi-Fi.").fixedSize(horizontal: false, vertical: true)
                }
                if let error = model.error ?? model.status?.error { Text(error).foregroundStyle(.red) }
                Divider()
                Toggle("Launch at login", isOn: Binding(get: { model.login }, set: { model.setLogin($0) }))
                Button("Quit Wasla") { NSApplication.shared.terminate(nil) }
            }.padding().frame(width: 320)
        } label: {
            if let image = NSImage(named: "MenuBarIcon") {
                let _ = { image.isTemplate = true }()
                Image(nsImage: image).opacity(model.status?.connected == true ? 1 : 0.45)
            } else { Image(systemName: model.status?.connected == true ? "link.circle.fill" : "link.circle") }
        }.menuBarExtraStyle(.window)
    }
}

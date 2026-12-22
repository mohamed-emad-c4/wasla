import SwiftUI
import AppKit
@preconcurrency import AVFoundation
import WaslaCore

/// The phone's screen, its apps and its camera in Wasla's own windows, over Android's wireless debugging.
@MainActor @Observable final class PhoneMirror {
    enum Kind: Hashable { case screen, camera, app(String) }
    private(set) var busy = false
    private(set) var message = ""
    private(set) var needsPairing = false
    private(set) var open: Set<Kind> = []
    private(set) var apps: [Scrcpy.App] = []
    var frontCamera = false
    var microphone = true
    var hearMicrophone = false { didSet { audio.muted = !hearMicrophone } }
    private(set) var extensionFolder: URL?
    private let server: Server
    @ObservationIgnored private var windows: [Kind: PhoneWindow] = [:]
    @ObservationIgnored private var browser: BrowserCamera?
    @ObservationIgnored private let audio = PhonePlayer()
    init(server: Server) {
        self.server = server
        audio.muted = true
        startBrowserCamera()
    }

    static func adb() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/Library/Android/sdk/platform-tools", "/opt/homebrew/bin", "/usr/local/bin", home + "/Library/Application Support/Wasla/scrcpy"]
            .map { $0 + "/adb" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    private static var serverFile: URL? { Bundle.main.url(forResource: "scrcpy-server", withExtension: nil) }

    /// Finds the phone among adb's devices, then runs `body` with what it needs.
    private func withPhone(_ waiting: String, _ body: @escaping @MainActor (String, String, URL) async -> Void) {
        guard !busy else { return }
        guard let adb = Self.adb() else { message = "adb is not installed. Run: brew install --cask android-platform-tools"; return }
        guard let file = Self.serverFile else { message = "This build of Wasla is missing a file. Build it with build-app.sh."; return }
        busy = true; message = "Looking for the phone…"
        server.phoneHost { [weak self] host in Task { @MainActor in
            guard let self else { return }
            guard let host else { self.busy = false; self.message = "Phone is not connected."; return }
            guard let serial = await Self.connect(adb: adb, host: host) else {
                self.busy = false; self.needsPairing = true
                self.message = "Turn on Wireless debugging on the phone (Developer options), then try again. The first time, pair this Mac below."
                return
            }
            self.message = waiting
            await body(adb, serial, file)
            self.busy = false
        } }
    }

    func show(_ kind: Kind, title: String) {
        if let window = windows[kind] { window.bringForward(); return }
        withPhone("Starting…") { [weak self] adb, serial, file in
            guard let self else { return }
            let source: Scrcpy.Source = switch kind {
            case .screen: .screen
            case .camera: .camera(front: self.frontCamera, microphone: self.microphone)
            case .app(let package): .app(package: package)
            }
            let session = ScrcpySession(adb: adb, serial: serial, server: file, source: source)
            let window = PhoneWindow(session: session, title: title, portrait: kind != .camera)
            if kind == .camera {
                let browser = self.browser, audio = self.audio
                session.onPacket = { browser?.video($0, config: $1) }
                session.onAudio = { browser?.audio($0); audio.play($0) }
            }
            session.onEnd = { [weak self] reason in Task { @MainActor in self?.message = reason; self?.windows[kind]?.close() } }
            window.closed = { [weak self] in
                guard let self else { return }
                self.windows[kind] = nil; self.open.remove(kind)
                if kind == .camera { self.browser?.ended(); self.audio.stop() }
                Task.detached { session.stop() }
            }
            do {
                try await Task.detached { try session.start() }.value
                self.windows[kind] = window; self.open.insert(kind); self.message = ""
                window.bringForward()
            } catch { self.message = error.localizedDescription }
        }
    }
    func close(_ kind: Kind) { windows[kind]?.close() }
    /// The camera and the microphone are chosen when the stream starts.
    func restartCamera() {
        guard open.contains(.camera) else { return }
        close(.camera); show(.camera, title: "Phone camera")
    }
    func closeAll() { windows.values.forEach { $0.close() } }

    func loadApps() {
        withPhone("Reading the list of apps…") { [weak self] adb, serial, file in
            do {
                let found = try await Task.detached { try ScrcpySession.apps(adb: adb, serial: serial, server: file) }.value
                self?.apps = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                self?.message = ""
            } catch { self?.message = error.localizedDescription }
        }
    }

    func pair(address: String, code: String) {
        guard !busy, let adb = Self.adb() else { return }
        busy = true; message = "Pairing…"
        Task {
            let arguments = ["pair", address.trimmingCharacters(in: .whitespaces), code.trimmingCharacters(in: .whitespaces)]
            let output = await Task.detached { ScrcpySession.adbRun(adb, arguments).output }.value
            busy = false
            if output.contains("Successfully paired") { needsPairing = false; message = "Paired. Try again." }
            else { message = "Pairing failed. Use the address and code shown under “Pair device with pairing code”." }
        }
    }
    private static func connect(adb: String, host: String) async -> String? {
        await Task.detached {
            for attempt in 0..<3 {
                let services = Adb.services(ScrcpySession.adbRun(adb, ["mdns", "services"]).output)
                if let serial = Adb.serial(host: host, devices: Adb.devices(ScrcpySession.adbRun(adb, ["devices"]).output), services: services) { return serial }
                for service in services where service.address.hasPrefix(host + ":") { _ = ScrcpySession.adbRun(adb, ["connect", service.address]) }
                // The adb server needs a moment to discover devices right after it starts.
                if attempt < 2 { try? await Task.sleep(for: .seconds(1)) }
            }
            return nil
        }.value
    }

    // MARK: the Chrome extension

    private func startBrowserCamera() {
        guard Bundle.main.bundleIdentifier != nil, let source = Bundle.main.url(forResource: "chrome-extension", withExtension: nil),
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = support.appendingPathComponent("Wasla/ChromeExtension")
        let key = "browserCameraToken"
        let token = UserDefaults.standard.string(forKey: key) ?? (UUID().uuidString + UUID().uuidString)
        UserDefaults.standard.set(token, forKey: key)
        do {
            // Refreshed at every launch, so an update of Wasla updates the extension on its next reload.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) where file.lastPathComponent != "config.js" {
                try Data(contentsOf: file).write(to: folder.appendingPathComponent(file.lastPathComponent), options: .atomic)
            }
            let config = folder.appendingPathComponent("config.js")
            try Data("self.WASLA_CONFIG = { port: \(BrowserCamera.port), token: \"\(token)\" };\n".utf8).write(to: config, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
            let browser = BrowserCamera(token: token, origins: ["chrome-extension://" + Self.extensionID])
            try browser.start()
            self.browser = browser; extensionFolder = folder
        } catch { message = "The Chrome camera could not start: \(error.localizedDescription)" }
    }
    /// Fixed by the key in the extension's manifest.
    static let extensionID = "blajiiglanhfoinagbciaglmejoochia"
}

/// Plays 48 kHz stereo 16-bit samples. Muted unless asked: next to the phone it would echo.
final class PhonePlayer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.wasla.phone-audio")
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var waiting = 0
    private var silent = false
    var muted: Bool {
        get { queue.sync { silent } }
        set { queue.async { self.silent = newValue; if newValue { self.tearDown() } } }
    }
    func stop() { queue.async { self.tearDown() } }
    private func tearDown() { node?.stop(); engine?.stop(); node = nil; engine = nil; waiting = 0 }
    func play(_ data: Data) { queue.async {
        guard !self.silent, let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { return }
        if self.engine == nil {
            let engine = AVAudioEngine(), node = AVAudioPlayerNode()
            engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: format)
            guard (try? engine.start()) != nil else { return }
            node.play(); self.engine = engine; self.node = node
        }
        let count = data.count / 4
        // Drops instead of drifting further and further behind.
        guard count > 0, self.waiting < 20, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let channels = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                for channel in 0..<2 { channels[channel][i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 4 + channel * 2, as: Int16.self))) / 32768 }
            }
        }
        self.waiting += 1
        self.node?.scheduleBuffer(buffer) { self.queue.async { self.waiting -= 1 } }
    } }
}

/// One window showing one stream, with the mouse and keyboard going back to the phone.
@MainActor final class PhoneWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let view: PhoneVideoView
    var closed: (() -> Void)?
    private var sized = false
    init(session: ScrcpySession, title: String, portrait: Bool) {
        let size = portrait ? NSSize(width: 360, height: 760) : NSSize(width: 800, height: 450)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        view = PhoneVideoView(session: session)
        super.init()
        window.title = title; window.isReleasedWhenClosed = false; window.delegate = self
        window.contentView = view; window.center()
        let renderer = view.display.sampleBufferRenderer
        session.onVideo = { sample in
            if renderer.status == .failed { renderer.flush() }
            renderer.enqueue(sample)
        }
        session.onSize = { [weak self] width, height in Task { @MainActor in self?.resize(width, height) } }
    }
    private func resize(_ width: Int, _ height: Int) {
        view.video = CGSize(width: width, height: height)
        let ratio = CGFloat(width) / CGFloat(height)
        let current = window.contentView?.frame.size ?? .zero
        let longest = sized ? max(current.width, current.height) : (ratio > 1 ? 800 : 760)
        sized = true
        window.contentAspectRatio = NSSize(width: width, height: height)
        window.setContentSize(ratio > 1 ? NSSize(width: longest, height: longest / ratio) : NSSize(width: longest * ratio, height: longest))
    }
    func bringForward() { NSApp.setActivationPolicy(.regular); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(view); NSApp.activate(ignoringOtherApps: true) }
    func close() { window.close() }
    func windowWillClose(_ notification: Notification) { closed?(); closed = nil }
}

final class PhoneVideoView: NSView {
    let display = AVSampleBufferDisplayLayer()
    var video = CGSize.zero
    private let session: ScrcpySession
    private var pressed = false
    init(session: ScrcpySession) {
        self.session = session
        super.init(frame: .zero)
        display.videoGravity = .resizeAspect; display.backgroundColor = NSColor.black.cgColor
        layer = display; wantsLayer = true
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var controls: Bool { Scrcpy.hasControl(session.source) }

    /// Where the event is in video pixels, and the video size; nil before the first frame.
    private func point(_ event: NSEvent, inside: Bool) -> (x: Int32, y: Int32, w: UInt16, h: UInt16)? {
        guard controls, video.width > 0, video.height > 0, bounds.width > 0, bounds.height > 0 else { return nil }
        let picture = AVMakeRect(aspectRatio: video, insideRect: bounds)
        let at = convert(event.locationInWindow, from: nil)
        if inside && !picture.contains(at) { return nil }
        let x = (at.x - picture.minX) / picture.width * video.width
        let y = (picture.maxY - at.y) / picture.height * video.height
        return (Int32(max(0, min(video.width - 1, x))), Int32(max(0, min(video.height - 1, y))), UInt16(video.width), UInt16(video.height))
    }
    private func touch(_ action: UInt8, _ event: NSEvent) {
        guard let p = point(event, inside: action == 0) else { return }
        if action == 0 { pressed = true } else if !pressed { return }
        if action == 1 { pressed = false }
        session.send(Scrcpy.touch(action: action, x: p.x, y: p.y, width: p.w, height: p.h))
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); touch(0, event) }
    override func mouseDragged(with event: NSEvent) { touch(2, event) }
    override func mouseUp(with event: NSEvent) { touch(1, event) }
    /// The right button is Android's Back.
    override func rightMouseDown(with event: NSEvent) { if controls { session.send(Scrcpy.back(down: true)) } }
    override func rightMouseUp(with event: NSEvent) { if controls { session.send(Scrcpy.back(down: false)) } }
    override func scrollWheel(with event: NSEvent) {
        guard let p = point(event, inside: true) else { return }
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 40 : 1
        session.send(Scrcpy.scroll(x: p.x, y: p.y, width: p.w, height: p.h, horizontal: event.scrollingDeltaX / unit, vertical: event.scrollingDeltaY / unit))
    }
    /// Return, Tab, Delete, Escape, forward delete, arrows: Android key codes by Mac key code.
    private static let keys: [UInt16: Int32] = [36: 66, 76: 66, 48: 61, 51: 67, 117: 112, 123: 21, 124: 22, 125: 20, 126: 19, 115: 122, 119: 123]
    override func keyDown(with event: NSEvent) {
        guard controls else { return }
        if event.keyCode == 53 { session.send(Scrcpy.back(down: true)); session.send(Scrcpy.back(down: false)); return }
        let flags = event.modifierFlags
        if flags.contains(.command) {
            if event.keyCode == 9, let text = NSPasteboard.general.string(forType: .string) { session.send(Scrcpy.paste(text)) }
            return
        }
        if let code = Self.keys[event.keyCode] {
            let meta: Int32 = flags.contains(.shift) ? 0x41 : 0
            session.send(Scrcpy.key(down: true, code: code, meta: meta)); session.send(Scrcpy.key(down: false, code: code, meta: meta))
        } else if let text = event.characters, !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) }) {
            session.send(Scrcpy.paste(text))
        }
    }
    /// ⌘V arrives here, not at keyDown, when a menu could claim it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard controls, window?.firstResponder === self, event.modifierFlags.contains(.command), event.keyCode == 9 else { return false }
        keyDown(with: event); return true
    }
}

private struct PairingFields: View {
    let mirror: PhoneMirror
    @State private var address = ""
    @State private var code = ""
    var body: some View {
        HStack {
            TextField("IP address:port", text: $address).frame(width: 180)
            TextField("Pairing code", text: $code).frame(width: 110)
            Button("Pair") { mirror.pair(address: address, code: code) }.disabled(address.isEmpty || code.isEmpty || mirror.busy)
        }
    }
}

struct MirrorStatus: View {
    let mirror: PhoneMirror
    var body: some View {
        if mirror.busy { ProgressView().controlSize(.small) }
        if !mirror.message.isEmpty { Text(mirror.message).fixedSize(horizontal: false, vertical: true) }
        if mirror.needsPairing { PairingFields(mirror: mirror) }
    }
}

struct ScreenCard: View {
    let mirror: PhoneMirror
    let connected: Bool
    var body: some View {
        GroupBox("Phone screen") {
            VStack(alignment: .leading) {
                HStack {
                    Button("Show phone screen") { mirror.show(.screen, title: "Phone screen") }.disabled(!connected || mirror.busy)
                    if mirror.open.contains(.screen) { Button("Close") { mirror.close(.screen) } }
                }
                Text("Click and drag to touch, right-click or Escape for Back, ⌘V to paste.").font(.caption)
                MirrorStatus(mirror: mirror)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct AppsView: View {
    let mirror: PhoneMirror
    let connected: Bool
    @State private var search = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Phone apps").font(.title.bold()); Spacer(); Button("Refresh") { mirror.loadApps() }.disabled(!connected || mirror.busy) }
            Text("Each app opens in its own window. The phone's screen stays as it is.").foregroundStyle(.secondary)
            MirrorStatus(mirror: mirror)
            TextField("Search apps", text: $search).textFieldStyle(.roundedBorder)
            List(mirror.apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.package.localizedCaseInsensitiveContains(search) }) { app in
                HStack {
                    VStack(alignment: .leading) { Text(app.name); Text(app.package).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    if mirror.open.contains(.app(app.package)) { Button("Close") { mirror.close(.app(app.package)) } }
                    Button("Open") { mirror.show(.app(app.package), title: app.name) }.disabled(!connected || mirror.busy)
                }
            }
        }.onAppear { if connected && mirror.apps.isEmpty { mirror.loadApps() } }
    }
}

struct CameraView: View {
    @Bindable var mirror: PhoneMirror
    let connected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Phone camera").font(.title.bold())
            Picker("Camera", selection: $mirror.frontCamera) { Text("Back").tag(false); Text("Front").tag(true) }.pickerStyle(.segmented).frame(width: 220)
                .onChange(of: mirror.frontCamera) { mirror.restartCamera() }
            Toggle("Send the phone's microphone", isOn: $mirror.microphone).onChange(of: mirror.microphone) { mirror.restartCamera() }
            Toggle("Play the microphone on this Mac (use headphones)", isOn: $mirror.hearMicrophone).disabled(!mirror.microphone)
            HStack {
                if mirror.open.contains(.camera) { Button("Turn camera off") { mirror.close(.camera) } }
                else { Button("Turn camera on") { mirror.show(.camera, title: "Phone camera") }.disabled(!connected || mirror.busy) }
            }
            MirrorStatus(mirror: mirror)
            if let folder = mirror.extensionFolder {
                GroupBox("Use it in Google Meet and Zoom (Chrome)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Once: open chrome://extensions in Chrome, turn on Developer mode, choose Load unpacked, and pick this folder:")
                        Text(folder.path).textSelection(.enabled).font(.caption.monospaced())
                        Button("Show folder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        Text("Then turn the camera on here and choose “Wasla phone” in the meeting. It works in Chrome only, not in the Zoom app.")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer()
        }
    }
}

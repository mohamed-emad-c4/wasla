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
    private(set) var open: Set<Kind> = [] { didSet { liveChanged() } }
    private(set) var microphoneOn = false { didSet { liveChanged() } }
    /// The menu bar marks what is running and for how long, since there may be no window to show it.
    @ObservationIgnored var liveStateChanged: ((Bool, Bool) -> Void)?
    /// The time is up and an answer is wanted.
    @ObservationIgnored var timeIsUp: ((Live) -> Void)?
    private(set) var timers: [Live: LiveTimer] = [:]
    /// Moves once a second while something is on, for the countdowns.
    private(set) var now = Date()
    /// Chosen on the pages before turning on; back to one minute after turning off.
    var lengths: [Live: LiveLength] = [:]
    var clocks: [Live: Date] = [:]
    @ObservationIgnored private var ticking: Task<Void, Never>?

    private func startTimer(_ live: Live, until kept: Date? = nil) {
        now = Date()
        let chosen = (lengths[live] ?? .minute).end(from: now, clock: clocks[live] ?? now.addingTimeInterval(3600))
        timers[live] = LiveTimer(end: kept ?? chosen ?? now.addingTimeInterval(LiveTimer.start))
        if ticking == nil {
            ticking = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    self.tick()
                }
            }
        }
        liveChanged()
    }
    private func stopTimer(_ live: Live) {
        guard timers.removeValue(forKey: live) != nil else { return }
        lengths[live] = nil
        LiveNotification.remove(live)
        if timers.isEmpty { ticking?.cancel(); ticking = nil }
        liveChanged()
    }
    func keep(_ live: Live, until end: Date) {
        guard timers[live] != nil else { return }
        now = Date(); timers[live] = LiveTimer(end: end)
        LiveNotification.remove(live); liveChanged()
    }
    func turnOff(_ live: Live) {
        if live == .camera { close(.camera) } else { stopMicrophone() }
    }
    private func tick() {
        now = Date()
        for live in Live.allCases {
            guard var timer = timers[live] else { continue }
            let event = timer.check(now)
            timers[live] = timer
            switch event {
            case .none: break
            case .ask: LiveNotification.post(live); timeIsUp?(live)
            case .off: turnOff(live); message = "The phone \(live.name) turned off: its time was up."
            }
        }
        liveChanged()
    }
    func timeLeft(_ live: Live) -> String { timers[live].map { " (" + LiveTimer.text($0.left(now)) + " left)" } ?? "" }
    /// What the menu bar shows next to the icon: the time left of whatever ends first.
    var menuTitle: String {
        guard let first = timers.values.min(by: { $0.end < $1.end }) else { return "" }
        return (first.asking ? " ● off in " : " ● ") + LiveTimer.text(first.left(now))
    }
    @ObservationIgnored private var awake: NSObjectProtocol?
    private func liveChanged() {
        let camera = open.contains(.camera), on = camera || microphoneOn
        liveStateChanged?(camera, microphoneOn)
        // With no window to see, App Nap would slow the stream the other app is using.
        if on, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Phone camera or microphone in use") }
        if !on, let token = awake { ProcessInfo.processInfo.endActivity(token); awake = nil }
    }
    private(set) var apps: [Scrcpy.App] = []
    private(set) var icons: [String: NSImage] = [:]
    @ObservationIgnored private var iconStore = AppIcons(folder: URL.applicationSupportDirectory.appendingPathComponent("Wasla/app-icons"))
    @ObservationIgnored private var iconBatch = 0
    var frontCamera = false
    var hearMicrophone = false { didSet { audio.muted = !hearMicrophone } }
    private let server: Server
    @ObservationIgnored private var windows: [Kind: PhoneWindow] = [:]
    @ObservationIgnored private let audio = PhonePlayer()
    @ObservationIgnored private var microphoneSession: ScrcpySession?
    /// The phone's sound, into the Mac's "Wasla" microphone when it is installed.
    @ObservationIgnored private var microphoneFeed: MicrophoneFeed?
    let systemCamera = SystemCamera()
    /// The camera's picture on the Camera page.
    @ObservationIgnored let preview = AVSampleBufferDisplayLayer()
    init(server: Server) {
        self.server = server
        audio.muted = true
        server.onFeatureMessage { [weak self] type, data in
            guard type == "app_icon", let wire = try? JSONDecoder().decode(AppIconWire.self, from: data) else { return }
            Task { @MainActor in self?.receive(wire) }
        }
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

    func show(_ kind: Kind, title: String, keeping end: Date? = nil) {
        if let window = windows[kind] { window.bringForward(); return }
        withPhone("Starting…") { [weak self] adb, serial, file in
            guard let self else { return }
            let source: Scrcpy.Source = switch kind {
            case .screen: .screen
            case .camera: .camera(front: self.frontCamera)
            case .app(let package): .app(package: package)
            }
            let session = ScrcpySession(adb: adb, serial: serial, server: file, source: source)
            let window = PhoneWindow(session: session, title: title, portrait: kind != .camera)
            if kind == .camera {
                // Other apps keep using the camera after the window is closed.
                window.hidesOnClose = true
                // The same frames go to the window and to the Mac's "Wasla" camera.
                let display = session.onVideo, feed = self.systemCamera.feed
                // Frames may be handed to a renderer from any thread.
                nonisolated(unsafe) let page = self.preview.sampleBufferRenderer
                session.onVideo = { sample in
                    display?(sample); feed.send(sample)
                    if page.status == .failed { page.flush() }
                    page.enqueue(sample)
                }
                feed.start()
            }
            session.onEnd = { [weak self] reason in Task { @MainActor in self?.message = reason; self?.windows[kind]?.close() } }
            window.closed = { [weak self] in
                guard let self else { return }
                self.windows[kind] = nil; self.open.remove(kind)
                if kind == .camera { self.stopTimer(.camera); self.systemCamera.feed.stop(); self.preview.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) }
                Task.detached { session.stop() }
            }
            do {
                try await Task.detached { try session.start() }.value
                self.windows[kind] = window; self.open.insert(kind); self.message = ""
                if kind == .camera { self.startTimer(.camera, until: end) }
                window.bringForward()
            } catch { self.message = error.localizedDescription }
        }
    }
    func close(_ kind: Kind) { windows[kind]?.close() }
    /// The side of the phone is chosen when the stream starts.
    func restartCamera() {
        guard open.contains(.camera) else { return }
        let end = timers[.camera]?.end
        close(.camera); show(.camera, title: "Phone camera", keeping: end)
    }
    func closeAll() { stopMicrophone(); windows.values.forEach { $0.close() } }

    func startMicrophone() {
        guard microphoneSession == nil else { return }
        withPhone("Starting…") { [weak self] adb, serial, file in
            guard let self else { return }
            let session = ScrcpySession(adb: adb, serial: serial, server: file, source: .microphone)
            let audio = self.audio, feed = MicrophoneFeed()
            session.onAudio = { audio.play($0); feed.play($0) }
            session.onEnd = { [weak self, weak session] reason in Task { @MainActor in
                guard let self, let session, self.microphoneSession === session else { return }
                self.message = reason; self.stopMicrophone()
            } }
            // Set before starting: a stream that ends at once still finds itself here.
            self.microphoneSession = session; self.microphoneFeed = feed
            do {
                try await Task.detached { try session.start() }.value
                if self.microphoneSession === session { self.microphoneOn = true; self.message = ""; self.startTimer(.microphone) }
            } catch { self.message = error.localizedDescription; self.stopMicrophone() }
        }
    }
    func stopMicrophone() {
        guard let session = microphoneSession else { return }
        microphoneSession = nil; microphoneOn = false
        stopTimer(.microphone)
        microphoneFeed?.stop(); microphoneFeed = nil
        audio.stop()
        Task.detached { session.stop() }
    }

    func loadApps(allIcons: Bool = false) {
        withPhone("Reading the list of apps…") { [weak self] adb, serial, file in
            do {
                let found = try await Task.detached { try ScrcpySession.apps(adb: adb, serial: serial, server: file) }.value
                self?.apps = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                self?.message = ""
                self?.loadIcons(all: allIcons)
            } catch { self?.message = error.localizedDescription }
        }
    }

    /// Shows what is on disk, then asks the phone for the rest over Wasla's own connection.
    func loadIcons(all: Bool = false) {
        for app in apps where icons[app.package] == nil {
            if let data = iconStore.cached(app.package) { icons[app.package] = NSImage(data: data) }
        }
        iconStore.want(apps.map(\.package), all: all)
        requestIcons()
    }
    private func requestIcons() {
        let names = iconStore.nextBatch()
        guard !names.isEmpty else { return }
        iconBatch += 1
        let batch = iconBatch
        server.sendFeature(AppIconsRequest(pkgs: names))
        Task {
            try? await Task.sleep(for: .seconds(20))
            if iconBatch == batch { iconStore.stop() }
        }
    }
    private func receive(_ wire: AppIconWire) {
        if let data = iconStore.receive(pkg: wire.pkg, icon: wire.icon) { icons[wire.pkg] = NSImage(data: data) }
        requestIcons()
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
                // adb can lose its discovery list while a device stays connected, so ask each one for its address.
                for device in Adb.devices(ScrcpySession.adbRun(adb, ["devices"]).output) where ScrcpySession.adbRun(adb, ["-s", device, "shell", "ip", "-f", "inet", "addr"]).output.contains(" " + host + "/") { return device }
                for service in services where service.address.hasPrefix(host + ":") { _ = ScrcpySession.adbRun(adb, ["connect", service.address]) }
                // The adb server needs a moment to discover devices right after it starts.
                if attempt < 2 { try? await Task.sleep(for: .seconds(1)) }
            }
            return nil
        }.value
    }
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
    var hidesOnClose = false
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
    /// The close button and ⌘W. `close()` above does not ask here.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if hidesOnClose { window.orderOut(nil) }
        return !hidesOnClose
    }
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
        VStack(alignment: .leading, spacing: 8) {
            Text("In the phone’s Developer options open Wireless debugging, choose “Pair device with pairing code”, and type what it shows.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("IP address:port", text: $address, prompt: Text("IP address:port")).labelsHidden().frame(width: 180)
                TextField("Pairing code", text: $code, prompt: Text("Pairing code")).labelsHidden().frame(width: 110)
                Button("Pair") { mirror.pair(address: address, code: code) }.disabled(address.isEmpty || code.isEmpty || mirror.busy)
            }.textFieldStyle(.roundedBorder)
        }
    }
}

struct MirrorStatus: View {
    let mirror: PhoneMirror
    var body: some View {
        if mirror.busy { ProgressView().controlSize(.small) }
        if !mirror.message.isEmpty { Note(text: mirror.message) }
        if mirror.needsPairing { PairingFields(mirror: mirror) }
    }
}

struct AppsView: View {
    let mirror: PhoneMirror
    let connected: Bool
    @State private var search = ""
    private var shown: [Scrcpy.App] { mirror.apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.package.localizedCaseInsensitiveContains(search) } }
    var body: some View {
        VStack(spacing: 0) {
            if mirror.busy || !mirror.message.isEmpty || mirror.needsPairing {
                VStack(alignment: .leading, spacing: 8) { MirrorStatus(mirror: mirror) }.padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
            if mirror.apps.isEmpty {
                ContentUnavailableView("No Apps Yet", systemImage: "square.grid.2x2", description: Text("Turn on Wireless debugging on the phone, then press Refresh."))
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8, alignment: .top)], spacing: 20) {
                        ForEach(shown) { cell($0) }
                    }.padding(16)
                }
            }
        }
        .navigationSubtitle(mirror.apps.isEmpty ? "" : "Click an app to open it in its own window")
        .searchable(text: $search, prompt: "Search apps")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Refresh", systemImage: "arrow.clockwise") { mirror.loadApps(allIcons: true) }.help("Refresh").disabled(!connected || mirror.busy) } }
        .onAppear { if connected { if mirror.apps.isEmpty { mirror.loadApps() } else { mirror.loadIcons() } } }
    }
    private func cell(_ app: Scrcpy.App) -> some View {
        let open = mirror.open.contains(.app(app.package))
        return Button { mirror.show(.app(app.package), title: app.name) } label: {
            VStack(spacing: 6) {
                AppTile(image: mirror.icons[app.package], name: app.name, size: 56)
                BidiText(app.name).font(.callout).lineLimit(2).multilineTextAlignment(.center)
                Circle().fill(open ? Color.secondary : .clear).frame(width: 4, height: 4)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!connected || mirror.busy).help(app.name)
        .accessibilityValue(open ? "Open" : "")
        .contextMenu {
            Button("Open") { mirror.show(.app(app.package), title: app.name) }.disabled(!connected || mirror.busy)
            if open { Button("Close") { mirror.close(.app(app.package)) } }
        }
    }
}

/// The camera's picture on its page: the same frames the window shows.
private struct CameraPreview: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    final class Host: NSView {
        var preview: CALayer?
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            preview?.frame = bounds
            CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> Host {
        let view = Host(); view.wantsLayer = true; view.preview = layer
        layer.videoGravity = .resizeAspect
        view.layer?.addSublayer(layer)
        return view
    }
    func updateNSView(_ view: Host, context: Context) { view.needsLayout = true }
}

struct CameraView: View {
    @Bindable var mirror: PhoneMirror
    let connected: Bool
    private var on: Bool { mirror.open.contains(.camera) }
    var body: some View {
        Form {
            if mirror.busy || !mirror.message.isEmpty || mirror.needsPairing { Section { MirrorStatus(mirror: mirror) } }
            Section {
                Picker(selection: $mirror.frontCamera) { Text("Back").tag(false); Text("Front").tag(true) } label: { Text("Camera"); Text("Which side of the phone") }
                    .pickerStyle(.segmented)
                    .onChange(of: mirror.frontCamera) { mirror.restartCamera() }
                LiveLimitRows(mirror: mirror, live: .camera)
                SystemCameraRow(camera: mirror.systemCamera)
            } header: { picture.padding(.bottom, 8) }
        }
        .pageForm()
        .navigationSubtitle(on ? "On. It stays on when its window is closed." : "Off")
        .toolbar {
            if on { ToolbarItem { Button("Show Window", systemImage: "macwindow") { mirror.show(.camera, title: "Phone camera") }.help("Show the camera window") } }
            ToolbarItem(placement: .primaryAction) {
                if on { Button { mirror.close(.camera) } label: { Label("Turn Off", systemImage: "video.slash").labelStyle(.titleAndIcon) } }
                else { Button { mirror.show(.camera, title: "Phone camera") } label: { Label("Turn On", systemImage: "video").labelStyle(.titleAndIcon) }.buttonStyle(.borderedProminent).disabled(!connected || mirror.busy) }
            }
        }
    }
    private var picture: some View {
        ZStack {
            Color.black
            if on {
                CameraPreview(layer: mirror.preview)
                if let timer = mirror.timers[.camera] {
                    HStack(spacing: 5) {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text("Live · \(LiveTimer.text(timer.left(mirror.now))) left").monospacedDigit()
                    }
                    .font(.subheadline).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.6), in: Capsule())
                    .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "video.slash").font(.system(size: 36, weight: .light)).accessibilityHidden(true)
                    Text("Camera is off")
                }.foregroundStyle(.gray)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct MicrophoneView: View {
    @Bindable var mirror: PhoneMirror
    let connected: Bool
    var body: some View {
        Form {
            if mirror.busy || !mirror.message.isEmpty || mirror.needsPairing { Section { MirrorStatus(mirror: mirror) } }
            Section {
                Toggle(isOn: Binding(get: { mirror.microphoneOn }, set: { if $0 { mirror.startMicrophone() } else { mirror.stopMicrophone() } })) {
                    Text("Phone microphone")
                    Text(mirror.microphoneOn ? "On. It stays on when the Wasla window is closed." : "Off")
                }.disabled(!mirror.microphoneOn && (!connected || mirror.busy))
                LiveLimitRows(mirror: mirror, live: .microphone)
                Toggle(isOn: $mirror.hearMicrophone) { Text("Play on this Mac"); Text("Use headphones, or you will hear an echo.") }
            }
            Section("Other Apps") { SystemMicrophoneRow() }
        }
        .pageForm()
        .navigationSubtitle("Works with or without the camera")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if mirror.microphoneOn { Button { mirror.stopMicrophone() } label: { Label("Turn Off", systemImage: "mic.slash").labelStyle(.titleAndIcon) } }
                else { Button { mirror.startMicrophone() } label: { Label("Turn On", systemImage: "mic").labelStyle(.titleAndIcon) }.buttonStyle(.borderedProminent).disabled(!connected || mirror.busy) }
            }
        }
    }
}

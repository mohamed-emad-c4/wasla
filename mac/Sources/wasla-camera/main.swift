import Foundation
@preconcurrency import CoreMediaIO
import IOKit.audio
import CoreVideo

// The "Wasla" camera other Mac apps see. Wasla.app writes the phone's frames into the sink
// stream, and they come out of the source stream. While nothing arrives it shows black.
// The IDs and the format are repeated in WaslaMac/SystemCamera.swift.
let width: Int32 = 1280, height: Int32 = 720, frameRate: Int32 = 30

func videoFormat() -> CMIOExtensionStreamFormat {
    var description: CMFormatDescription?
    CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCVPixelFormatType_32BGRA, width: width, height: height, extensions: nil, formatDescriptionOut: &description)
    let duration = CMTime(value: 1, timescale: frameRate)
    return CMIOExtensionStreamFormat(formatDescription: description!, maxFrameDuration: duration, minFrameDuration: duration, validFrameDurations: nil)
}

func blackFrame(at time: CMTime) -> CMSampleBuffer? {
    var pixels: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    CVPixelBufferCreate(nil, Int(width), Int(height), kCVPixelFormatType_32BGRA, attributes, &pixels)
    guard let pixels else { return nil }
    CVPixelBufferLockBaseAddress(pixels, [])
    memset(CVPixelBufferGetBaseAddress(pixels), 0, CVPixelBufferGetDataSize(pixels))
    CVPixelBufferUnlockBaseAddress(pixels, [])
    var format: CMFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: frameRate), presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &sample)
    return sample
}

final class Stream: NSObject, CMIOExtensionStreamSource, @unchecked Sendable {
    let formats = [videoFormat()]
    private(set) var stream: CMIOExtensionStream!
    var started: (CMIOExtensionClient?) -> Void = { _ in }
    var stopped: () -> Void = {}
    private var client: CMIOExtensionClient?

    init(name: String, id: String, direction: CMIOExtensionStream.Direction) {
        super.init()
        stream = CMIOExtensionStream(localizedName: name, streamID: UUID(uuidString: id)!, direction: direction, clockType: .hostTime, source: self)
    }
    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup]
    }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let result = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { result.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { result.frameDuration = CMTime(value: 1, timescale: frameRate) }
        if properties.contains(.streamSinkBufferQueueSize) { result.sinkBufferQueueSize = 3 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { result.sinkBuffersRequiredForStartup = 1 }
        return result
    }
    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { self.client = client; return true }
    func startStream() throws { started(client) }
    func stopStream() throws { stopped() }
}

final class Device: NSObject, CMIOExtensionDeviceSource, @unchecked Sendable {
    private(set) var device: CMIOExtensionDevice!
    private let output = Stream(name: "Wasla", id: "6B0E3A52-6A0B-4E0C-9C1B-2F6A4B7D1E02", direction: .source)
    private let input = Stream(name: "Wasla input", id: "6B0E3A52-6A0B-4E0C-9C1B-2F6A4B7D1E03", direction: .sink)
    private let queue = DispatchQueue(label: "dev.wasla.camera")
    private var timer: DispatchSourceTimer?
    private var watchers = 0
    private var feeding = false
    private var lastFrame = DispatchTime(uptimeNanoseconds: 0)

    override init() {
        super.init()
        device = CMIOExtensionDevice(localizedName: "Wasla", deviceID: UUID(uuidString: "6B0E3A52-6A0B-4E0C-9C1B-2F6A4B7D1E01")!, legacyDeviceID: nil, source: self)
        output.started = { [unowned self] _ in queue.async { self.watch(1) } }
        output.stopped = { [unowned self] in queue.async { self.watch(-1) } }
        input.started = { [unowned self] client in queue.async { if let client { self.feeding = true; self.consume(from: client) } } }
        input.stopped = { [unowned self] in queue.async { self.feeding = false } }
        try! device.addStream(output.stream)
        try! device.addStream(input.stream)
    }
    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }
    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let result = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { result.transportType = kIOAudioDeviceTransportTypeVirtual }
        if properties.contains(.deviceModel) { result.model = "Wasla phone camera" }
        return result
    }
    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    private func watch(_ change: Int) {
        watchers = max(0, watchers + change)
        if watchers == 0 { timer?.cancel(); timer = nil; return }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / Double(frameRate))
        timer.setEventHandler { [unowned self] in
            guard DispatchTime.now().uptimeNanoseconds - lastFrame.uptimeNanoseconds > 1_000_000_000 else { return }
            if let sample = blackFrame(at: CMClockGetTime(CMClockGetHostTimeClock())) { send(sample) }
        }
        timer.resume(); self.timer = timer
    }
    private func send(_ sample: CMSampleBuffer) {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        output.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: UInt64(max(0, time.seconds) * 1_000_000_000))
    }
    private func consume(from client: CMIOExtensionClient) {
        guard feeding else { return }
        input.stream.consumeSampleBuffer(from: client) { [weak self] sample, sequence, _, _, error in
            guard let self else { return }
            queue.async {
                if let sample {
                    self.lastFrame = .now()
                    if self.watchers > 0 { self.send(sample) }
                    let now = UInt64(CMClockGetTime(CMClockGetHostTimeClock()).seconds * 1_000_000_000)
                    self.input.stream.notifyScheduledOutputChanged(CMIOExtensionScheduledOutput(sequenceNumber: sequence, hostTimeInNanoseconds: now))
                }
                // An empty queue answers at once, so ask again a moment later.
                if sample == nil || error != nil { self.queue.asyncAfter(deadline: .now() + 0.01) { self.consume(from: client) } }
                else { self.consume(from: client) }
            }
        }
    }
}

final class Provider: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private let device = Device()
    override init() {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: nil)
        try! provider.addDevice(device.device)
    }
    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}
    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }
    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let result = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { result.manufacturer = "Wasla" }
        return result
    }
    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}

let source = Provider()
CMIOExtensionProvider.startService(provider: source.provider)
CFRunLoopRun()

import SwiftUI
import SystemExtensions
import CoreMediaIO
@preconcurrency import AVFoundation
import VideoToolbox
import os

/// Installs the camera extension (Sources/wasla-camera) and tells the Camera page how that went.
@MainActor @Observable final class SystemCamera: NSObject, OSSystemExtensionRequestDelegate {
    private static let identifier = "dev.wasla.mac.camera"
    private(set) var status = ""
    @ObservationIgnored let feed = CameraFeed()

    /// Only a build signed with a developer account carries the extension.
    let included = FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Library/SystemExtensions/dev.wasla.mac.camera.systemextension").path)

    func install() {
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Self.identifier, queue: .main)
        request.delegate = self
        status = "Installing…"
        OSSystemExtensionManager.shared.submitRequest(request)
        AVCaptureDevice.requestAccess(for: .video) { _ in }
    }
    nonisolated func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties, withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        MainActor.assumeIsolated { status = "Allow Wasla in System Settings → General → Login Items & Extensions → Camera Extensions." }
    }
    nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        MainActor.assumeIsolated { status = result == .completed ? "Ready. Pick “Wasla” as the camera in Zoom or FaceTime." : "Restart the Mac to finish." }
    }
    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        MainActor.assumeIsolated { status = error.localizedDescription }
    }
}

/// Decodes the phone's H.264 and writes each frame into the camera extension's sink stream.
final class CameraFeed: @unchecked Sendable {
    private static let deviceUID = "6B0E3A52-6A0B-4E0C-9C1B-2F6A4B7D1E01"
    private let queue = DispatchQueue(label: "dev.wasla.camera-feed")
    private var on = false
    private var received = 0, written = 0
    private var lastState = ""
    /// One line per change, in `log show --predicate 'subsystem == "dev.wasla.mac"'`.
    private func note(_ state: String) { if state != lastState { lastState = state; Logger(subsystem: "dev.wasla.mac", category: "camera").notice("\(state, privacy: .public)") } }
    private var decoder: VTDecompressionSession?
    private var decoderFormat: CMFormatDescription?
    private var scaler: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var output: (device: CMIODeviceID, stream: CMIOStreamID, buffers: CMSimpleQueue)?

    func start() { queue.async { self.on = true } }
    func stop() { queue.async {
        self.on = false
        if let output = self.output { CMIODeviceStopStream(output.device, output.stream) }
        self.output = nil
        if let decoder = self.decoder { VTDecompressionSessionInvalidate(decoder) }
        self.decoder = nil; self.decoderFormat = nil
    } }

    func send(_ sample: CMSampleBuffer) {
        nonisolated(unsafe) let sample = sample
        queue.async { self.decode(sample) }
    }

    private func decode(_ sample: CMSampleBuffer) {
        received += 1
        if received % 90 == 1 { lastState = ""; note("frames from phone \(received), written \(written), queue \(output.map { CMSimpleQueueGetCount($0.buffers) } ?? -1)") }
        guard on, let format = CMSampleBufferGetFormatDescription(sample) else { note("dropped: feed off or no format"); return }
        guard connect() else { note("the Wasla camera device or its sink is not available"); return }
        if decoder == nil || !CMFormatDescriptionEqual(format, otherFormatDescription: decoderFormat) {
            if let decoder { VTDecompressionSessionInvalidate(decoder) }
            decoder = nil
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: attributes, outputCallback: nil, decompressionSessionOut: &decoder)
            decoderFormat = format
        }
        guard let decoder else { return }
        // Without the asynchronous flag the handler runs before this returns, on this queue.
        VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            guard status == noErr, let image else { self?.note("decode failed \(status)"); return }
            self?.write(image)
        }
    }

    /// Fits the frame into 1280×720 with black bars, so a turned phone is not stretched.
    private func write(_ image: CVImageBuffer) {
        if scaler == nil {
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &scaler)
            if let scaler { VTSessionSetProperty(scaler, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Letterbox) }
            let attributes = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: 1280, kCVPixelBufferHeightKey: 720, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            CVPixelBufferPoolCreate(nil, nil, attributes, &pool)
        }
        guard let scaler, let pool, let output, CMSimpleQueueGetCount(output.buffers) < CMSimpleQueueGetCapacity(output.buffers) else { return }
        var pixels: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels)
        guard let pixels, VTPixelTransferSessionTransferImage(scaler, from: image, to: pixels) == noErr else { return }
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var frame: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &frame)
        guard let frame else { return }
        let retained = Unmanaged.passRetained(frame)
        if CMSimpleQueueEnqueue(output.buffers, element: retained.toOpaque()) != noErr { retained.release() } else { written += 1 }
    }

    /// Finds the extension's device and starts its sink, the second of its two streams.
    private func connect() -> Bool {
        if output != nil { return true }
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        for device in Self.objects(system, kCMIOHardwarePropertyDevices) where Self.string(device, kCMIODevicePropertyDeviceUID) == Self.deviceUID {
            let streams = Self.objects(device, kCMIODevicePropertyStreams)
            guard streams.count == 2 else { note("the device has \(streams.count) streams"); return false }
            var buffers: Unmanaged<CMSimpleQueue>?
            guard CMIOStreamCopyBufferQueue(streams[1], { _, _, _ in }, nil, &buffers) == noErr, let buffers,
                  CMIODeviceStartStream(device, streams[1]) == noErr else { return false }
            output = (device, streams[1], buffers.takeRetainedValue())
            return true
        }
        return false
    }
    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }
    private static func objects(_ object: CMIOObjectID, _ selector: Int) -> [CMIOObjectID] {
        var address = address(selector), size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var result = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, &result) == noErr else { return [] }
        return result
    }
    private static func string(_ object: CMIOObjectID, _ selector: Int) -> String? {
        var address = address(selector), used: UInt32 = 0
        var value: Unmanaged<CFString>?
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<CFString>.size), &used, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

struct SystemCameraCard: View {
    let camera: SystemCamera
    var body: some View {
        if camera.included {
            HStack {
                SettingText(title: "Use in other Mac apps", subtitle: camera.status.isEmpty ? "Adds a camera named “Wasla”. Turn the camera on here first." : camera.status)
                Button("Add camera") { camera.install() }.buttonStyle(.pill)
            }.card(padding: 18)
        }
    }
}

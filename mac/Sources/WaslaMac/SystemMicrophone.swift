import SwiftUI
import CoreAudio
import AudioToolbox
import os

/// The "Wasla" microphone (mac/MicDriver): finding it, and installing or removing it.
enum SystemMicrophone {
    static let deviceUID = "dev.wasla.mic"
    private static let folder = "/Library/Audio/Plug-Ins/HAL"
    static var installed: Bool { FileManager.default.fileExists(atPath: folder + "/Wasla.driver") }

    static func device(_ uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name = uid as CFString, id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &name) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), pointer, &size, &id)
        }
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    /// Both need an administrator: macOS asks for the password in its own window.
    /// Restarting coreaudiod is what makes it see the change; sound stops for a second.
    @MainActor static func set(installed: Bool) -> String? {
        guard let source = Bundle.main.url(forResource: "Wasla", withExtension: "driver")?.path else { return "This build of Wasla has no microphone." }
        let target = folder + "/Wasla.driver"
        var command = "rm -rf '\(target)'"
        if installed {
            let quoted = "'" + source.replacingOccurrences(of: "'", with: "'\\''") + "'"
            command += " && ditto \(quoted) '\(target)' && chown -R root:wheel '\(target)'"
        }
        command += " && killall coreaudiod"
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
        return error?[NSAppleScript.errorMessage] as? String
    }
}

/// Plays the phone's 48 kHz stereo 16-bit samples into the "Wasla" device, and nowhere else.
/// An audio queue is tied to the device by name; an AVAudioEngine stops when the device
/// reports a change, and touches the Mac's own output on the way.
final class MicrophoneFeed: @unchecked Sendable {
    private let lock = DispatchQueue(label: "dev.wasla.microphone-feed")
    private let callbacks = DispatchQueue(label: "dev.wasla.microphone-done")
    private var queue: AudioQueueRef?
    private var waiting = 0

    func play(_ data: Data) { lock.async {
        guard data.count >= 4, let queue = self.queue ?? self.open(), self.waiting < 20 else { return }
        var buffer: AudioQueueBufferRef?
        guard AudioQueueAllocateBuffer(queue, UInt32(data.count), &buffer) == noErr, let buffer else { return }
        data.withUnsafeBytes { buffer.pointee.mAudioData.copyMemory(from: $0.baseAddress!, byteCount: data.count) }
        buffer.pointee.mAudioDataByteSize = UInt32(data.count)
        guard AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr else { AudioQueueFreeBuffer(queue, buffer); return }
        self.waiting += 1
    } }
    func stop() { lock.async {
        if let queue = self.queue { AudioQueueDispose(queue, true) }
        self.queue = nil; self.waiting = 0
    } }

    private func open() -> AudioQueueRef? {
        guard SystemMicrophone.device(SystemMicrophone.deviceUID) != nil else { return nil }
        var format = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var made: AudioQueueRef?
        let status = AudioQueueNewOutputWithDispatchQueue(&made, &format, 0, callbacks) { [weak self] queue, buffer in
            AudioQueueFreeBuffer(queue, buffer)
            self?.lock.async { if let self, self.queue == queue { self.waiting -= 1 } }
        }
        guard status == noErr, let made else { return nil }
        var uid = SystemMicrophone.deviceUID as CFString
        let chosen = withUnsafePointer(to: &uid) { AudioQueueSetProperty(made, kAudioQueueProperty_CurrentDevice, $0, UInt32(MemoryLayout<CFString>.size)) }
        // Without the device it would play out loud on the Mac, so it does not start at all.
        let started = chosen == noErr ? AudioQueueStart(made, nil) : chosen
        Logger(subsystem: "dev.wasla.mac", category: "audio").notice("microphone queue: \(started, privacy: .public)")
        guard started == noErr else { AudioQueueDispose(made, true); return nil }
        queue = made; waiting = 0
        return made
    }
}

struct SystemMicrophoneCard: View {
    @State private var installed = SystemMicrophone.installed
    @State private var problem: String?
    var body: some View {
        HStack {
            SettingText(title: "Microphone for other Mac apps", subtitle: problem ?? (installed ? "Pick “Wasla” as the microphone. Turn the camera on here first." : "Adds a microphone named “Wasla”. Asks for this Mac's password."))
            Button(installed ? "Remove microphone" : "Add microphone") {
                problem = SystemMicrophone.set(installed: !installed)
                installed = SystemMicrophone.installed
            }.buttonStyle(.pill)
        }.card(padding: 18)
    }
}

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
/// The samples cross the Wi-Fi in bursts, so a short reserve is kept: the audio queue takes
/// from it at a steady pace, and a late burst uses up the reserve instead of leaving a gap.
final class MicrophoneFeed: @unchecked Sendable {
    private static let bytesPerSecond = 192_000
    /// Held before sound starts, and again after it ran out. It is also the delay added.
    private static let reserve = bytesPerSecond / 4
    /// More than this waiting means the phone ran ahead; the oldest is dropped.
    private static let most = bytesPerSecond * 7 / 10
    private let lock = DispatchQueue(label: "dev.wasla.microphone-feed")
    private var queue: AudioQueueRef?
    private var pending = Data()
    private var filling = true
    private var gaps = 0, dropped = 0, longest = 0.0, last = 0.0, reported = 0.0

    func play(_ data: Data) { lock.async {
        guard self.queue != nil || self.open() else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if self.last > 0 { self.longest = max(self.longest, now - self.last) }
        self.last = now
        self.pending.append(data)
        if self.pending.count > Self.most {
            let extra = (self.pending.count - Self.reserve) / 4 * 4
            self.pending.removeFirst(extra); self.dropped += extra
        }
        if now - self.reported >= 10 {
            Logger(subsystem: "dev.wasla.mac", category: "audio").notice("last 10 s: \(self.gaps, privacy: .public) gaps, \(self.dropped * 1000 / Self.bytesPerSecond, privacy: .public) ms dropped, longest wait for sound \(Int(self.longest * 1000), privacy: .public) ms")
            self.gaps = 0; self.dropped = 0; self.longest = 0; self.reported = now
        }
    } }
    func stop() { lock.async {
        if let queue = self.queue { AudioQueueDispose(queue, true) }
        self.queue = nil; self.pending = Data(); self.filling = true; self.last = 0
    } }

    /// Hands the queue its next piece: the phone's sound, or silence while the reserve builds up.
    private func fill(_ queue: AudioQueueRef, _ buffer: AudioQueueBufferRef) {
        let size = Int(buffer.pointee.mAudioDataBytesCapacity)
        if filling, pending.count >= Self.reserve { filling = false }
        if !filling, pending.count < size { filling = true; gaps += 1 }
        memset(buffer.pointee.mAudioData, 0, size)
        if !filling {
            pending.withUnsafeBytes { buffer.pointee.mAudioData.copyMemory(from: $0.baseAddress!, byteCount: size) }
            pending.removeFirst(size)
        }
        buffer.pointee.mAudioDataByteSize = UInt32(size)
        AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
    }

    private func open() -> Bool {
        guard SystemMicrophone.device(SystemMicrophone.deviceUID) != nil else { return false }
        var format = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var made: AudioQueueRef?
        // The callback runs on `lock`, like everything else that touches the reserve.
        let status = AudioQueueNewOutputWithDispatchQueue(&made, &format, 0, lock) { [weak self] queue, buffer in
            if let self, self.queue == queue { self.fill(queue, buffer) }
        }
        guard status == noErr, let made else { return false }
        var uid = SystemMicrophone.deviceUID as CFString
        let chosen = withUnsafePointer(to: &uid) { AudioQueueSetProperty(made, kAudioQueueProperty_CurrentDevice, $0, UInt32(MemoryLayout<CFString>.size)) }
        queue = made; filling = true; reported = ProcessInfo.processInfo.systemUptime
        for _ in 0..<4 {
            var buffer: AudioQueueBufferRef?
            if AudioQueueAllocateBuffer(made, 4096, &buffer) == noErr, let buffer { fill(made, buffer) }
        }
        // Without the device it would play out loud on the Mac, so it does not start at all.
        let started = chosen == noErr ? AudioQueueStart(made, nil) : chosen
        Logger(subsystem: "dev.wasla.mac", category: "audio").notice("microphone queue: \(started, privacy: .public)")
        guard started == noErr else { AudioQueueDispose(made, true); queue = nil; return false }
        return true
    }
}

struct SystemMicrophoneCard: View {
    @State private var installed = SystemMicrophone.installed
    @State private var problem: String?
    var body: some View {
        HStack {
            SettingText(title: "Microphone for other Mac apps", subtitle: problem ?? (installed ? "Pick “Wasla” as the microphone. Turn the microphone on here first." : "Adds a microphone named “Wasla”. Asks for this Mac's password."))
            Button(installed ? "Remove microphone" : "Add microphone") {
                problem = SystemMicrophone.set(installed: !installed)
                installed = SystemMicrophone.installed
            }.buttonStyle(.pill)
        }.card(padding: 18)
    }
}

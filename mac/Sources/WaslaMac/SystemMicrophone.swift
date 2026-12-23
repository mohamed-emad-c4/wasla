import SwiftUI
import CoreAudio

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

# Architecture

| Folder | Contents |
| --- | --- |
| `mac/` | SwiftUI app; connection logic in `WaslaCore`, separate from the UI |
| `mobile/` | Flutter screens (Dart) and native Kotlin under `mobile/android/` |
| `protocol/` | Messages and test fixtures both sides must pass |

On the phone, Flutter draws the screens. Kotlin runs the background service, TLS, notifications, the clipboard tile, Share and saving files, so the connection stays up with the UI closed. They talk over platform channels.

## Pairing and connection

```mermaid
sequenceDiagram
  participant M as Mac
  participant P as Phone
  M->>P: QR: certificate fingerprint, address, one-time code
  P->>M: TLS 1.3, checks the Mac's fingerprint
  P->>M: hello with code
  M->>P: welcome (stores the phone's fingerprint)
  loop every 10 s
    P->>M: ping
  end
```

The Mac listens and advertises `_wasla._tcp` with Bonjour. The phone finds it, or tries the last known address. Messages are length-prefixed JSON on one control connection; files go on separate connections with SHA-256 and resume. See [the protocol](../protocol/PROTOCOL.md).

## Features

| Feature | Mac | Phone |
| --- | --- | --- |
| Files, Finder | Drop targets; WebDAV on 127.0.0.1 translated to `fs_*` messages | Share sheet, All files access |
| Notifications, media, calls | System notifications | `NotificationListenerService`, `MediaSessionManager`, `TelecomManager` |
| SMS, codes, contacts | Messages, Calls and Contacts pages; codes marked concealed on the clipboard | `content://sms`, `SmsManager`, `CallLog`, `ContactsContract` |
| Scheduled messages | Picks the time | Stores the list and sends with `AlarmManager` |
| Clipboard | Watches `NSPasteboard`, skipping passwords | Writes directly; reads after a tap |
| Scanner | Receives a PDF | ML Kit Document Scanner |
| Remote | AppleScript for volume, `CGEvent` for slides | Buttons |
| Right-click send | macOS Service in `Info.plist` | none |
| Screen, apps, camera, mic | Own client for `scrcpy-server` 5.2, H.264 through AVFoundation | Wireless debugging |

The scrcpy protocol changes between versions, so the server file is pinned in `mac/vendor/scrcpy` and the client is isolated in `WaslaCore/Scrcpy*.swift`.

**System camera:** a Camera Extension inside the app receives 1280×720 frames from the app and republishes them. It needs a paid signature; other builds leave it out.

**Microphone:** an AudioServerPlugIn (`mac/MicDriver`) installed to `/Library/Audio/Plug-Ins/HAL` with administrator rights. The app plays the phone's sound into it, keeping a quarter second in reserve against Wi-Fi delay.

## Decisions

| Choice | Instead of | Why |
| --- | --- | --- |
| Flutter with Kotlin | All Kotlin | Flutter was already set up |
| Swift / SwiftUI on Mac | Flutter | Native menu bar, notifications and look |
| Connection in a Kotlin service | Dart in a background service | Stability |
| TCP + TLS with simple messages | HTTP, gRPC, QUIC | Fewest libraries, fits two devices |
| Built from scratch plus the scrcpy server | Forking KDE Connect | Own design and a real Mac app |

## Limits and risks

| Limit | Depends on |
| --- | --- |
| No background clipboard reading | Android 10+ |
| Wireless debugging needed for screen and camera; may turn off after restart | Android 11+ |
| Sideloaded apps need "Allow restricted settings" for notification access | Android 13+ |
| Verification code text may be hidden in notifications | Android 15+ |
| `targetSdk` must stay 36: apps targeting 37 get code SMS three hours late | Android 17 |
| Local network permission | Android 17 |
| No call audio to the Mac; `Android/data` and `Android/obb` closed | Android |
| The background service may be killed; exclude Wasla from sleeping apps | Samsung |

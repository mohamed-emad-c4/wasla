<p align="center"><img src="design/logo/Wasla-Icon.png" width="110" alt="Wasla logo"></p>
<h1 align="center">Wasla · وَصلة</h1>
<p align="center">Your Android phone on your Mac, over your own Wi-Fi. No server, no account.</p>

<p align="center"><img src="docs/screenshots/overview.jpg" width="820" alt="Wasla on the Mac"></p>

Wasla (Arabic for "link") is a native macOS app (SwiftUI) and an Android app (Flutter and Kotlin). Scan a QR code once, and the two find each other again by themselves. It is a personal project, tried on one Mac and one Samsung phone, and you build it yourself.

## How it works

```mermaid
flowchart LR
  subgraph Mac
    M[Wasla for macOS]
  end
  subgraph Phone
    P[Wasla for Android]
    S[scrcpy-server]
  end
  P -- "TLS 1.3 on your Wi-Fi: files, messages, notifications" --> M
  M -- "adb over Wireless debugging: screen, apps, camera, mic" --> S
```

## Features

- **Files:** drag and drop, Share from the phone, browse and edit phone files, open the phone in Finder, right-click **Send to Phone with Wasla**, resume and history.
- **Photos:** gallery, automatic transfer of new camera photos, scan paper to PDF.
- **Communication:** notifications with reply, SMS and scheduled messages, verification codes copied to the Mac, call history, contacts, incoming calls.
- **Phone:** battery, find my phone, media controls, shared clipboard, links both ways.
- **Use the phone:** mirror and control the screen, run an app in its own window, use it as a camera and microphone.
- **Remote:** control the Mac's volume and slides from the phone.

| | |
| --- | --- |
| <img src="docs/screenshots/messages.jpg" alt="Messages on the Mac"> | <p align="center"><img src="docs/screenshots/phone-home.jpg" width="220" alt="Android app"></p> |

The pictures are design mockups with made-up data; the apps follow them but are not pixel-identical.

## What needs what

Everything needs the two devices paired and on the same Wi-Fi. Most features need nothing more than the matching permission.

| Feature | Wireless debugging | Paid Apple signature | Mac password |
| --- | :---: | :---: | :---: |
| Files, Finder, photos, notifications, SMS, codes, calls, clipboard, links, remote | | | |
| Screen mirroring, app windows | Yes | | |
| Camera inside Wasla (Android 12+) | Yes | | |
| "Wasla" camera in Zoom, FaceTime, Meet | Yes | Yes | |
| Microphone and "Wasla" mic in other apps (Android 12+) | Yes | | Yes, once |

| Permission | Used by |
| --- | --- |
| Phone: All files access (Android 11+) | Browsing files, Finder, photos |
| Phone: notification access | Notifications, media controls, incoming calls |
| Phone: SMS, contacts, call log, phone | Messages, codes, calls and contacts |
| Phone: camera | Scanning the pairing code |
| Mac: Local Network, notifications | Connecting and alerts |
| Mac: Automation, Accessibility | Sending the browser page, volume and slides |

Without a paid signature the build is signed ad hoc: the camera still shows in Wasla's window, but other apps cannot use it. Scanning to PDF needs Google Play services. The "Wasla" microphone has been tried with a signed build only.

## Quick start

You need macOS 15+ with Swift 6, an Android 10+ phone, Flutter 3.47+, Android SDK 36 and JDK 17.

```bash
git clone https://github.com/mohamed-emad-c4/wasla.git
```

```bash
cd wasla/mac && bash scripts/build-app.sh && open build/Wasla.app
```

```bash
cd ../mobile && flutter build apk --release && adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Then open both apps and scan the Mac's QR code with the phone. Full steps, screen and camera setup, signing and tests are in [docs/SETUP.md](docs/SETUP.md).

## Security

- TLS 1.3 with certificates on both sides; each device pins the other's fingerprint.
- The pairing code is single use, lasts 5 minutes and is cancelled after 5 wrong tries. Only one phone is paired.
- The phone's key is in Android Keystore; the Mac's key is a file protected by file permissions.
- Wasla has no server. The QR and document scanners use Google ML Kit, under its own terms.

## Limits

Same Wi-Fi only. Call audio stays on the phone. Phone-to-Mac clipboard takes one tap. `Android/data` and `Android/obb` cannot be browsed. Verification codes are reliable from SMS only.

## Documentation

[Setup](docs/SETUP.md) · [Requirements](docs/REQUIREMENTS.md) · [Architecture](docs/ARCHITECTURE.md) · [Protocol](protocol/PROTOCOL.md)

## Credits

Wasla bundles the unmodified `scrcpy-server` 5.2 from [scrcpy](https://github.com/Genymobile/scrcpy) under the [Apache License 2.0](mac/vendor/scrcpy/LICENSE). It also uses [mobile_scanner](https://pub.dev/packages/mobile_scanner) and [Google ML Kit Document Scanner](https://developers.google.com/ml-kit/vision/doc-scanner).

<p align="center">
  <img src="design/logo/Wasla-Icon.png" width="120" alt="Wasla logo">
</p>

<h1 align="center">Wasla · وَصلة</h1>

<p align="center">
  Your Android phone, on your Mac, over your own Wi-Fi.<br>
  No server, no account.
</p>

<p align="center">
  <b>English</b> · <a href="README.ar.md">العربية</a>
</p>

<p align="center">
  <img src="docs/screenshots/overview.jpg" width="820" alt="Wasla on the Mac: the Overview page">
</p>

Wasla (Arabic for "link") is two apps: a native macOS app (SwiftUI) and an Android app (Flutter with Kotlin). Scan a QR code once, and the two find each other again by themselves.

It is a personal project, tried on one Mac and one Samsung phone. There is no download: you build both apps yourself.

## Features

| Area | What you can do from the Mac |
| --- | --- |
| **Files** | Drag and drop to the phone, "Share" from the phone, browse phone storage, open it as a volume in Finder, edit a phone file in place, resume broken transfers, transfer history |
| **Photos** | Browse the gallery, download in original or smaller size, send new camera photos automatically, scan paper to PDF |
| **Communication** | Notifications with reply and dismiss, SMS, scheduled messages, quick replies, call history, contacts, see who is calling and reject or silence |
| **Phone** | Battery status, ring a lost phone, media controls, shared clipboard, send links both ways |
| **Use the phone** | Mirror and control the screen, run an Android app in its own window, use the phone as a camera and microphone |
| **Remote** | Control the Mac's volume and slides from the phone |

## Screenshots

These are the design mockups, filled with made-up sample data. The apps follow them but are not pixel-identical.

| Phone files | Messages |
| --- | --- |
| <img src="docs/screenshots/files.jpg" alt="Phone files"> | <img src="docs/screenshots/messages.jpg" alt="Messages"> |

<p align="center">
  <img src="docs/screenshots/camera.jpg" width="620" alt="Camera page">
</p>

<p align="center">
  <img src="docs/screenshots/phone-home.jpg" width="250" alt="Android app: home">
  &nbsp;&nbsp;
  <img src="docs/screenshots/phone-settings.jpg" width="250" alt="Android app: settings">
</p>

## What each feature needs

Every feature needs the two devices paired and on the same Wi-Fi. Beyond that, there are four extra conditions:

- 🛠️ **Wireless debugging** turned on in the phone's Developer options, plus `adb` on the Mac
- ✍️ **Paid Apple Developer signature** on the Mac app
- 🔑 **Mac administrator password**, once
- 📱 **A permission** on the phone or the Mac

| Feature | 🛠️ Wireless debugging | ✍️ Apple signature | 🔑 Mac password | 📱 Permission |
| --- | :---: | :---: | :---: | --- |
| Pairing and auto-reconnect | | | | Mac: Local Network. Phone: camera (to scan), background use |
| Send and receive files | | | | |
| Browse phone files, edit in place | | | | Phone: All files access (Android 11+) |
| Phone storage in Finder | | | | Phone: All files access |
| Photo gallery, automatic photo transfer | | | | Phone: All files access |
| Scan paper to PDF | | | | Phone: Google Play services |
| Notifications | | | | Phone: notification access. Mac: notifications |
| SMS and scheduled messages | | | | Phone: SMS and contacts |
| Call history, contacts, dial | | | | Phone: call log, contacts, phone |
| Incoming call: reject or silence | | | | Phone: notification access, phone |
| Media controls | | | | Phone: notification access |
| Battery status, find my phone | | | | |
| Shared clipboard | | | | |
| Links | | | | Mac: Automation (to read the browser page) |
| Phone as a Mac remote | | | | Mac: Automation (volume), Accessibility (slides) |
| **Screen mirroring and control** | **Yes** | | | |
| **Android app in its own window** | **Yes** | | | |
| **Camera, shown inside Wasla** | **Yes** | | | Android 12+ |
| **"Wasla" camera in Zoom, FaceTime, Meet** | **Yes** | **Yes** | | Mac: approve the system extension |
| **Microphone, including "Wasla" mic in other apps** | **Yes** | | **Yes** | Android 12+ |

**What happens without them**

- **No Wireless debugging:** screen, app windows, camera and microphone do not start. Everything else works.
- **No paid signature:** the build is signed ad hoc and has no system camera. The camera still shows in Wasla's own window.
- **No Mac password:** the "Wasla" microphone device is not installed, so other apps cannot pick it.
- **A missing permission:** only the features that use it are off.

The "Wasla" microphone has been tried with a signed build only.

## Requirements

| | |
| --- | --- |
| **Mac** | macOS 15 or later, Xcode with Swift 6 |
| **Phone** | Android 10 or later (some features need 11 or 12, see above) |
| **Build tools** | Flutter 3.47 or later, Android SDK 36, JDK 17 |
| **Optional** | `adb`, for screen, apps, camera and microphone |

## Build and install

```bash
git clone https://github.com/mohamed-emad-c4/wasla.git
```

### Mac app

```bash
cd wasla/mac && bash scripts/build-app.sh && open build/Wasla.app
```

Allow **Local Network** when macOS asks.

### Android app

1. On Samsung: turn off **Auto Blocker** while installing (Settings, then Security and privacy).
2. Turn on **Developer options** (tap Build number 7 times), then **USB debugging**, and connect the cable.
3. From the `wasla` folder:

```bash
cd mobile && flutter build apk --release && adb install -r build/app/outputs/flutter-apk/app-release.apk
```

The release APK is signed with your local debug key. That is fine for your own phone, not for distribution.

### Pair them

1. Open Wasla on the Mac. It shows a QR code.
2. Open Wasla on the phone and tap **Scan QR Code**.
3. Tap **Allow** for background use. On Samsung, also add Wasla to **Never sleeping apps**.
4. Allow the other permissions for the features you want. If Android blocks one, open Wasla's App info, then the menu, then **Allow restricted settings**.

### Screen, apps, camera and microphone

1. Install `adb`:

```bash
brew install --cask android-platform-tools
```

2. On the phone, turn on **Developer options**, then **Wireless debugging**.
3. The first time, choose **Pair device with pairing code** on the phone and type what it shows into Wasla.

Wireless debugging may turn itself off after the phone restarts. A computer paired this way has broad control of the phone, so pair only your own, and turn it off when you do not need it.

### System camera (paid Apple Developer account)

macOS only loads a camera extension from an app signed by a paid team.

1. In your Apple Developer account, create an App ID with the **System Extension** capability, a development certificate and a provisioning profile.
2. The bundle ID `dev.wasla.mac` is written in `mac/scripts/build-app.sh` and `mac/Sources/WaslaMac/SystemCamera.swift`. If you cannot register it, change it in both.
3. Build with your own values:

```bash
cd mac && WASLA_TEAM=YOURTEAMID WASLA_IDENTITY="Apple Development: you@example.com (XXXXXXXXXX)" WASLA_APP_PROFILE=/path/to/profile.provisionprofile bash scripts/build-app.sh
```

4. Move the app to `/Applications`, open it, press **Add Camera**, and approve the extension in System Settings.

## Security and privacy

- The connection is **TLS 1.3 with certificates on both sides**. Each device pins the other's certificate fingerprint.
- The QR code carries the Mac's fingerprint and a **single-use code** that lasts 5 minutes and is cancelled after 5 wrong tries.
- Only one phone is paired at a time. Other devices are refused.
- The phone's key is kept in Android Keystore. The Mac's key is a file in `~/Library/Application Support/Wasla`, protected by file permissions.
- Notification content is never written to disk.
- Deleting or overwriting a phone file from the Mac moves the old one to `Wasla Trash`. Deleting inside the trash is permanent.
- The Finder volume is served only on the Mac itself (`127.0.0.1`), with a password.
- Screen, camera and microphone travel over Android's Wireless debugging connection, not over Wasla's.
- Wasla has no server of its own. The QR scanner and document scanner use Google ML Kit, which has its own terms.

## Known limits

- Same Wi-Fi only. No USB transfer and no access from outside your network.
- Call audio never reaches the Mac: a call dialled from the Mac is spoken on the phone.
- Android does not allow reading the clipboard in the background, so phone to Mac takes one tap.
- `Android/data` and `Android/obb` cannot be browsed.
- Newer Android versions may hide the text of verification codes in notifications.
- Both apps are in English.

## Project layout

| Folder | Contents |
| --- | --- |
| [`mac/`](mac/) | macOS app, core library, camera extension, microphone driver, tests |
| [`mobile/`](mobile/) | Android app: Flutter screens, Kotlin service |
| [`protocol/`](protocol/) | The [wire protocol](protocol/PROTOCOL.md) and fixtures both sides test against |
| [`docs/`](docs/) | [Requirements](docs/REQUIREMENTS.md) and [architecture](docs/ARCHITECTURE.md) (Arabic) |
| [`design/`](design/) | Logo and UI mockups |

### Tests

```bash
cd mac && swift test
```

```bash
cd mobile && flutter test && (cd android && ./gradlew :app:testDebugUnitTest)
```

## Credits and licences

- [scrcpy](https://github.com/Genymobile/scrcpy) by Genymobile: Wasla bundles the unmodified `scrcpy-server` 5.2 under the [Apache License 2.0](mac/vendor/scrcpy/LICENSE). Screen, app windows, camera and microphone are built on it.
- [mobile_scanner](https://pub.dev/packages/mobile_scanner) for reading the QR code.
- [Google ML Kit Document Scanner](https://developers.google.com/ml-kit/vision/doc-scanner) for scanning paper.

# Setup

## Mac app

```bash
cd mac && bash scripts/build-app.sh && open build/Wasla.app
```

Allow **Local Network** when macOS asks.

## Android app

1. On Samsung, turn off **Auto Blocker** while installing (Settings, then Security and privacy).
2. Turn on **Developer options** (tap Build number 7 times), then **USB debugging**, and connect the cable.
3. Build and install:

```bash
cd mobile && flutter build apk --release && adb install -r build/app/outputs/flutter-apk/app-release.apk
```

The APK is signed with your local debug key: fine for your own phone, not for distribution.

## Pairing

1. Open Wasla on the Mac. It shows a QR code.
2. On the phone, tap **Scan QR Code**.
3. Allow background use. On Samsung, also add Wasla to **Never sleeping apps**.
4. Allow the permissions for the features you want. If Android blocks one, open Wasla's App info, then the menu, then **Allow restricted settings**.

## Screen, apps, camera and microphone

1. Install `adb` on the Mac:

```bash
brew install --cask android-platform-tools
```

2. On the phone, turn on **Wireless debugging** in Developer options.
3. The first time, choose **Pair device with pairing code** and type what it shows into Wasla.

Wireless debugging may turn off after the phone restarts. A computer paired this way has broad control of the phone, so pair only your own.

## System camera (paid Apple Developer account)

macOS loads a camera extension only from an app signed by a paid team.

1. Create an App ID with the **System Extension** capability, a development certificate and a provisioning profile.
2. The bundle ID `dev.wasla.mac` is in `mac/scripts/build-app.sh` and `mac/Sources/WaslaMac/SystemCamera.swift`. If you cannot register it, change it in both.
3. Build with your own values:

```bash
cd mac && WASLA_TEAM=YOURTEAMID WASLA_IDENTITY="Apple Development: you@example.com (XXXXXXXXXX)" WASLA_APP_PROFILE=/path/to/profile.provisionprofile bash scripts/build-app.sh
```

4. Move the app to `/Applications`, open it, press **Add Camera**, and approve the extension in System Settings.

## Tests

```bash
cd mac && swift test
```

```bash
cd mobile && flutter test && (cd android && ./gradlew :app:testDebugUnitTest)
```

## Project layout

| Folder | Contents |
| --- | --- |
| `mac/` | macOS app, core library, camera extension, microphone driver |
| `mobile/` | Android app: Flutter screens, Kotlin service |
| `protocol/` | Wire protocol and fixtures both sides test against |
| `design/` | Logo and UI mockups |

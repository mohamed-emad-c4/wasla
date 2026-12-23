#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --disable-sandbox
BIN=$(swift build -c release --disable-sandbox --show-bin-path)
# WASLA_APP builds somewhere else, for when the bundle in build/ is running.
APP="${WASLA_APP:-$PWD/build/Wasla.app}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/WaslaMac" "$APP/Contents/MacOS/WaslaMac"
# iconutil rejects iconsets whose files carry extended attributes or AppleDouble companions.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/AppIcon.iconset"
cp -X ../design/logo/export/macos/AppIcon.iconset/*.png "$TMP/AppIcon.iconset/"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp ../design/logo/export/macos/MenuBarIcon*.png "$APP/Contents/Resources/"
cp vendor/scrcpy/scrcpy-server "$APP/Contents/Resources/"
cp vendor/scrcpy/LICENSE "$APP/Contents/Resources/scrcpy-LICENSE"
# A bundle built over an older one must not keep the extension that was removed.
rm -rf "$APP/Contents/Resources/chrome-extension"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.wasla.mac</string>
<key>CFBundleName</key><string>Wasla</string>
<key>CFBundleExecutable</key><string>WaslaMac</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSServices</key><array><dict>
  <key>NSMenuItem</key><dict><key>default</key><string>Send to Phone with Wasla</string></dict>
  <key>NSMessage</key><string>sendToPhone</string>
  <key>NSPortName</key><string>Wasla</string>
  <key>NSSendFileTypes</key><array><string>public.data</string></array>
  <key>NSRequiredContext</key><dict/>
</dict></array>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSAppleEventsUsageDescription</key><string>Wasla reads the address of the page you send to your phone, and changes the volume when you use the phone as a remote.</string>
<key>NSLocalNetworkUsageDescription</key><string>Wasla connects to your phone on your local network.</string>
<key>NSBonjourServices</key><array><string>_wasla._tcp</string></array>
</dict></plist>
PLIST
# The "Wasla" microphone, carried inside the app until the Camera page installs it.
MIC="$APP/Contents/Resources/Wasla.driver"
rm -rf "$MIC"; mkdir -p "$MIC/Contents/MacOS"
clang -bundle -O2 -fvisibility=hidden -mmacosx-version-min=15.0 MicDriver/WaslaMic.c -framework CoreAudio -framework CoreFoundation -o "$MIC/Contents/MacOS/Wasla"
cat > "$MIC/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.wasla.mic</string>
<key>CFBundleName</key><string>Wasla microphone</string>
<key>CFBundleExecutable</key><string>Wasla</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFPlugInFactories</key><dict><key>6B0E3A52-6A0B-4E0C-9C1B-2F6A4B7D1E10</key><string>WaslaMicFactory</string></dict>
<key>CFPlugInTypes</key><dict><key>443ABAB8-E7B3-491A-B985-BEB9187030DB</key><array><string>6B0E3A52-6A0B-4E0C-9C1B-2F6A4B7D1E10</string></array></dict>
</dict></plist>
PLIST
codesign --force --sign "${WASLA_IDENTITY:--}" "$MIC"

# The system camera needs a paid Apple Developer team: WASLA_TEAM, WASLA_IDENTITY, and the app's
# provisioning profile in WASLA_APP_PROFILE (the extension needs none). Without WASLA_TEAM
# the app is signed ad hoc and carries no extension.
rm -rf "$APP/Contents/Library/SystemExtensions" "$APP/Contents/embedded.provisionprofile"
if [ -z "${WASLA_TEAM:-}" ]; then
  codesign --force --sign - "$APP"
else
  GROUP="$WASLA_TEAM.dev.wasla.mac"
  EXT="$APP/Contents/Library/SystemExtensions/dev.wasla.mac.camera.systemextension"
  mkdir -p "$EXT/Contents/MacOS"
  cp "$BIN/wasla-camera" "$EXT/Contents/MacOS/dev.wasla.mac.camera"
  cp "$WASLA_APP_PROFILE" "$APP/Contents/embedded.provisionprofile"
  cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.wasla.mac.camera</string>
<key>CFBundleName</key><string>Wasla camera</string>
<key>CFBundleExecutable</key><string>dev.wasla.mac.camera</string>
<key>CFBundlePackageType</key><string>SYSX</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSSystemExtensionUsageDescription</key><string>Shows your phone's camera to other apps on this Mac.</string>
<key>CMIOExtension</key><dict><key>CMIOExtensionMachServiceName</key><string>$GROUP.camera</string></dict>
</dict></plist>
PLIST
  plutil -insert NSCameraUsageDescription -string "Wasla sends your phone's camera to the Wasla camera on this Mac." "$APP/Contents/Info.plist"
  plutil -insert NSSystemExtensionUsageDescription -string "Adds your phone as a camera." "$APP/Contents/Info.plist"
  entitlements() { # $1 the lines that differ between the two bundles
    cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>
$1
</dict></plist>
PLIST
  }
  entitlements "<key>com.apple.security.app-sandbox</key><true/>" > "$TMP/camera.entitlements"
  entitlements "<key>com.apple.application-identifier</key><string>$WASLA_TEAM.dev.wasla.mac</string><key>com.apple.developer.team-identifier</key><string>$WASLA_TEAM</string><key>com.apple.developer.system-extension.install</key><true/><key>com.apple.security.device.camera</key><true/><key>com.apple.security.automation.apple-events</key><true/>" > "$TMP/app.entitlements"
  codesign --force --options runtime --entitlements "$TMP/camera.entitlements" --sign "$WASLA_IDENTITY" "$EXT"
  codesign --force --options runtime --entitlements "$TMP/app.entitlements" --sign "$WASLA_IDENTITY" "$APP"
fi
echo "Built $APP"

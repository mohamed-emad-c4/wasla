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
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSAppleEventsUsageDescription</key><string>Wasla reads the address of the page you send to your phone, and changes the volume when you use the phone as a remote.</string>
<key>NSLocalNetworkUsageDescription</key><string>Wasla connects to your phone on your local network.</string>
<key>NSBonjourServices</key><array><string>_wasla._tcp</string></array>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"

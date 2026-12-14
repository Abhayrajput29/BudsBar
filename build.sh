#!/bin/zsh
# Builds BudsBar.app into ./build (no Xcode project needed).
set -euo pipefail
cd "${0:A:h}"

APP=build/BudsBar.app
mkdir -p build
# Never remove the last known-good workspace bundle until compilation, packaging, and signing
# have all succeeded. This script deliberately never writes to /Applications.
STAGE_ROOT=$(mktemp -d "$PWD/build/.BudsBar.stage.XXXXXX")
STAGE_APP="$STAGE_ROOT/BudsBar.app"
trap 'rm -rf "$STAGE_ROOT"' EXIT
mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources"

# Universal binary: Apple silicon and Intel.
for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 \
        -target "$arch-apple-macos14.0" \
        -framework IOBluetooth -framework SwiftUI -framework Carbon -framework ServiceManagement \
        Sources/*.swift -o "$STAGE_ROOT/BudsBar-$arch"
    [[ -x "$STAGE_ROOT/BudsBar-$arch" ]] || { echo "build failed ($arch)"; exit 1; }
done
lipo -create "$STAGE_ROOT/BudsBar-arm64" "$STAGE_ROOT/BudsBar-x86_64" -output "$STAGE_APP/Contents/MacOS/BudsBar"

# App icon, drawn once by tools/MakeIcon.swift.
if [[ ! -f build/AppIcon.icns ]]; then
    rm -rf build/AppIcon.iconset
    swift tools/MakeIcon.swift build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$STAGE_APP/Contents/Resources/AppIcon.icns"

cat > "$STAGE_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>BudsBar</string>
    <key>CFBundleDisplayName</key><string>BudsBar</string>
    <key>CFBundleIdentifier</key><string>app.budsbar.oneplus</string>
    <key>CFBundleExecutable</key><string>BudsBar</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.3.5</string>
    <key>CFBundleVersion</key><string>9</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>BudsBar talks to your earbuds to switch noise cancellation, equalizer, and settings.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$STAGE_APP"
BACKUP="$STAGE_ROOT/previous.app"
if [[ -e "$APP" ]]; then mv "$APP" "$BACKUP"; fi
if ! mv "$STAGE_APP" "$APP"; then
    [[ -e "$BACKUP" ]] && mv "$BACKUP" "$APP"
    exit 1
fi
rm -rf "$BACKUP"
echo "Built $APP"

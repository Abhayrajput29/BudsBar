#!/bin/zsh
# Builds BudsBar.app into ./build (no Xcode project needed).
set -euo pipefail
cd "${0:A:h}"

APP=build/BudsBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Universal binary: Apple silicon and Intel.
for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 \
        -target "$arch-apple-macos14.0" \
        -framework IOBluetooth -framework SwiftUI -framework Carbon -framework ServiceManagement \
        Sources/*.swift -o "build/BudsBar-$arch" 2>&1 | grep -v "^$" || true
    [[ -x "build/BudsBar-$arch" ]] || { echo "build failed ($arch)"; exit 1; }
done
lipo -create build/BudsBar-arm64 build/BudsBar-x86_64 -output "$APP/Contents/MacOS/BudsBar"
rm build/BudsBar-arm64 build/BudsBar-x86_64

# App icon, drawn once by tools/MakeIcon.swift.
if [[ ! -f build/AppIcon.icns ]]; then
    rm -rf build/AppIcon.iconset
    swift tools/MakeIcon.swift build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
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

codesign --force --sign - "$APP"
echo "Built $APP"

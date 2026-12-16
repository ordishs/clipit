#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${VERSION:-1.0.0}"

ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/ClipIt"
APP="build/ClipIt.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/ClipIt"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp LICENSE "$APP/Contents/Resources/LICENSE"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ClipIt</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>gi.masa.clipit</string>
    <key>CFBundleName</key><string>ClipIt</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if [ -n "${RELEASE:-}" ]; then
    IDENTITY="${CODESIGN_IDENTITY:-Developer ID Application: Simon Ordish (83K7DKZ4B9)}"
else
    IDENTITY="${CODESIGN_IDENTITY:--}"
fi
TIMESTAMP="--timestamp=none"
[ -n "${RELEASE:-}" ] && TIMESTAMP="--timestamp"
codesign --force --options runtime $TIMESTAMP --sign "$IDENTITY" --identifier gi.masa.clipit "$APP"

if [ "${1:-}" = "install" ]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/ClipIt.app"
    cp -R "$APP" "$HOME/Applications/ClipIt.app"
    echo "Installed to $HOME/Applications/ClipIt.app"
fi

#!/usr/bin/env bash
# cargo build -> swiftc -> .app bundle
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Keyswap.app"

cargo build --release -p keyswap_core
LIB_DIR="target/release"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc macos/App.swift macos/Translator.swift macos/Settings.swift \
  -O \
  -I bridge \
  -L "$LIB_DIR" -lkeyswap_core \
  -framework Cocoa -framework Carbon -framework SwiftUI -framework Translation \
  -o "$APP/Contents/MacOS/Keyswap"

mkdir -p "$APP/Contents/Resources"
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
swift macos/make_icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"
if [[ -f "assets/donate-qr.jpg" ]]; then
  cp "assets/donate-qr.jpg" "$APP/Contents/Resources/donate-qr.jpg"
fi

# Derive version automatically from the latest git tag (e.g. 1.1.0) and commit count.
APP_VERSION="${APP_VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || echo '1.0.0')}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo '1')}"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Keyswap</string>
  <key>CFBundleIdentifier</key><string>com.example.keyswap</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleName</key><string>Keyswap</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
  <key>NSHumanReadableCopyright</key><string>Keyswap</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# Use a stable signing identity so macOS keeps the Accessibility grant across rebuilds.
# Set SIGN_IDENTITY to the name of a Code Signing cert in your keychain; falls back to ad-hoc.
SIGN_IDENTITY="${SIGN_IDENTITY:-Keyswap Dev}"
if ! codesign --force --sign "$SIGN_IDENTITY" "$APP" >/dev/null 2>&1; then
  echo "warning: signing with '$SIGN_IDENTITY' failed, falling back to ad-hoc" >&2
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "Built $APP"

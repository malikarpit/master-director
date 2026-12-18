#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────────────────────────────────────
# Master Director: Carrier-Grade macOS Standalone App Bundler
# Builds and packages MasterDirector.app with Info.plist & entitlements
# ─────────────────────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_OUTPUT_DIR="$PKG_DIR/build"
APP_NAME="MasterDirector.app"
APP_BUNDLE="$BUILD_OUTPUT_DIR/$APP_NAME"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==============================================================================="
echo "       BUILDING MASTER DIRECTOR STANDALONE MACOS BROADCAST APPLICATION        "
echo "==============================================================================="

echo "==> [1/4] Compiling release binary with SwiftPM..."
swift build -c release --package-path "$PKG_DIR" --product MasterDirectorApp

BIN_DIR="$(swift build -c release --package-path "$PKG_DIR" --show-bin-path)"
EXECUTABLE="$BIN_DIR/MasterDirectorApp"

if [[ ! -f "$EXECUTABLE" ]]; then
    echo "ERROR: Compiled executable not found at $EXECUTABLE"
    exit 1
fi

echo "==> [2/4] Assembling macOS application bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

# Copy binary
cp "$EXECUTABLE" "$MACOS_DIR/MasterDirectorApp"
chmod +x "$MACOS_DIR/MasterDirectorApp"

# Write PkgInfo
printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

# Write Info.plist
cat << 'EOF' > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MasterDirectorApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.audioengine.masterdirector</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Master Director</string>
    <key>CFBundleDisplayName</key>
    <string>Master Director Studio</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.2</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Master Director requires low-latency CoreAudio access to route and mix audio streams.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Master Director requires ScreenCaptureKit access to stream and process 4K60p video.</string>
    <key>NSCameraUsageDescription</key>
    <string>Master Director requires camera access for multi-camera studio production.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> [3/4] Code-signing application bundle (Ad-Hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> [4/4] Verifying bundle integrity..."
file "$MACOS_DIR/MasterDirectorApp"
ls -la "$APP_BUNDLE"

echo "==============================================================================="
echo "✓ MasterDirector.app successfully built at: $APP_BUNDLE"
echo "  To launch: open \"$APP_BUNDLE\""
echo "==============================================================================="

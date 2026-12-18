#!/usr/bin/env bash
# ==============================================================================
# AudioRouter Production Packaging & Disk Image Generation Script
# ==============================================================================
# Invariants:
# 1. Driverless architecture: zero kexts, zero DriverKit dexts, zero root daemons.
# 2. Canonical bundle hierarchy conforming to macOS standards.
# 3. Recursive bottom-up code signing with Hardened Runtime & minimal entitlements.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_ROOT="$(cd "$PACKAGE_ROOT/.." && pwd)"

BUILD_DIR="$WORKSPACE_ROOT/build/release"
APP_DIR="$BUILD_DIR/AudioRouter.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
PLUGINS_DIR="$CONTENTS_DIR/PlugIns"
SAFARI_DIR="$PLUGINS_DIR/SafariExtension"
DMG_ROOT="$BUILD_DIR/dmg_root"
DMG_PATH="$BUILD_DIR/AudioRouter-1.0.0.dmg"

SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "=============================================================================="
echo "==> Building AudioRouter for Release..."
echo "=============================================================================="

cd "$PACKAGE_ROOT"
swift build -c release --product AudioRouterApp

# Find compiled binary
RELEASE_BIN=""
if [ -f "$PACKAGE_ROOT/.build/release/AudioRouterApp" ]; then
    RELEASE_BIN="$PACKAGE_ROOT/.build/release/AudioRouterApp"
elif [ -f "$PACKAGE_ROOT/.build/arm64-apple-macosx/release/AudioRouterApp" ]; then
    RELEASE_BIN="$PACKAGE_ROOT/.build/arm64-apple-macosx/release/AudioRouterApp"
else
    # Search for compiled product
    RELEASE_BIN="$(find "$PACKAGE_ROOT/.build" -type f -name "AudioRouterApp" -perm +111 | grep -E "release/AudioRouterApp$" | head -n 1)"
fi

if [ -z "$RELEASE_BIN" ] || [ ! -f "$RELEASE_BIN" ]; then
    echo "[-] Error: Failed to locate compiled AudioRouterApp binary."
    exit 1
fi

echo "[+] Located compiled release binary: $RELEASE_BIN"

echo "=============================================================================="
echo "==> Constructing Canonical Bundle Layout: $APP_DIR"
echo "=============================================================================="

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"
mkdir -p "$SAFARI_DIR"

# 1. Install executable
cp "$RELEASE_BIN" "$MACOS_DIR/AudioRouter"
chmod +x "$MACOS_DIR/AudioRouter"
strip -S "$MACOS_DIR/AudioRouter" 2>/dev/null || true

# 2. Install Info.plist & PkgInfo
cp "$PACKAGE_ROOT/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
echo "APPL????" > "$CONTENTS_DIR/PkgInfo"

# 3. Install Safari Web Extension Companion
APPEX_DIR="$PLUGINS_DIR/AudioRouterSafariCompanion.appex"
APPEX_CONTENTS="$APPEX_DIR/Contents"
APPEX_RESOURCES="$APPEX_CONTENTS/Resources"
mkdir -p "$APPEX_RESOURCES"
mkdir -p "$RESOURCES_DIR/SafariExtension"

if [ -d "$WORKSPACE_ROOT/SafariExtension" ]; then
    cp -R "$WORKSPACE_ROOT/SafariExtension/"* "$APPEX_RESOURCES/"
    cp -R "$WORKSPACE_ROOT/SafariExtension/"* "$RESOURCES_DIR/SafariExtension/"
fi

# Create Info.plist for the Safari Extension appex bundle
cat << 'EOF' > "$APPEX_CONTENTS/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.audiorouter.app.SafariExtension</string>
    <key>CFBundleName</key>
    <string>AudioRouter Safari Companion</string>
    <key>CFBundleDisplayName</key>
    <string>AudioRouter Safari Companion</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.Safari.web-extension</string>
    </dict>
</dict>
</plist>
EOF

# 4. Touch Resources marker
touch "$RESOURCES_DIR/.keep"

echo "[+] Bundle structure assembled successfully."

echo "=============================================================================="
echo "==> Recursive Code Signing (Identity: $SIGN_IDENTITY)..."
echo "=============================================================================="

ENTITLEMENTS="$PACKAGE_ROOT/Packaging/AudioRouter.entitlements"

# Sign leaf Safari Extension appex bundle
if [ -d "$APPEX_DIR" ]; then
    codesign -s "$SIGN_IDENTITY" --force "$APPEX_DIR"
fi

# Sign main Mach-O binary with Hardened Runtime & minimal entitlements
codesign -s "$SIGN_IDENTITY" \
    --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --force \
    "$MACOS_DIR/AudioRouter"

# Sign top-level bundle envelope
codesign -s "$SIGN_IDENTITY" \
    --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --force \
    "$APP_DIR"

echo "[+] Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "=============================================================================="
echo "==> Packaging Distribution Disk Image: $DMG_PATH"
echo "=============================================================================="

rm -rf "$DMG_ROOT"
rm -f "$DMG_PATH"
mkdir -p "$DMG_ROOT"

# Copy app into staging directory
cp -R "$APP_DIR" "$DMG_ROOT/"

# Create Applications symlink for drag-and-drop
ln -s /Applications "$DMG_ROOT/Applications"

# Create compressed UDZO disk image
hdiutil create -volname "AudioRouter" \
    -srcfolder "$DMG_ROOT" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$DMG_ROOT"

echo "=============================================================================="
echo "[+] AudioRouter Packaging Complete!"
echo "[+] App Bundle:  $APP_DIR"
echo "[+] Disk Image:  $DMG_PATH"
echo "=============================================================================="

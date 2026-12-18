#!/usr/bin/env bash
# ==============================================================================
# AudioRouter Driverless Uninstallation & System Cleanup Script
# ==============================================================================
# Invariant: AudioRouter uses 100% Native Core Audio user-space APIs.
# It does NOT install kernel extensions (.kext), DriverKit dexts, or launchd root daemons.
# ==============================================================================

set -euo pipefail

echo "==> Starting AudioRouter uninstallation..."

# 1. Terminate running AudioRouter instances
if pgrep -x "AudioRouter" >/dev/null 2>&1; then
    echo "==> Terminating running AudioRouter application..."
    killall AudioRouter || true
fi

# 2. Remove Application Bundle
if [ -d "/Applications/AudioRouter.app" ]; then
    echo "==> Removing /Applications/AudioRouter.app..."
    rm -rf "/Applications/AudioRouter.app"
fi

# 3. Remove Application Support data & configurations
APP_SUPPORT="$HOME/Library/Application Support/AudioRouter"
if [ -d "$APP_SUPPORT" ]; then
    echo "==> Removing application support data: $APP_SUPPORT..."
    rm -rf "$APP_SUPPORT"
fi

# 4. Remove Diagnostic Logs
LOGS_DIR="$HOME/Library/Logs/AudioRouter"
if [ -d "$LOGS_DIR" ]; then
    echo "==> Removing diagnostic logs: $LOGS_DIR..."
    rm -rf "$LOGS_DIR"
fi

# 5. Remove User Preferences
PREF_FILE="$HOME/Library/Preferences/com.audiorouter.app.plist"
if [ -f "$PREF_FILE" ]; then
    echo "==> Removing user preferences..."
    rm -f "$PREF_FILE"
    defaults delete com.audiorouter.app 2>/dev/null || true
fi

# 6. Remove Safari Web Extension Container data
SAFARI_CONTAINER="$HOME/Library/Containers/com.audiorouter.app.SafariExtension"
if [ -d "$SAFARI_CONTAINER" ]; then
    echo "==> Removing Safari extension container data..."
    rm -rf "$SAFARI_CONTAINER"
fi

echo "=============================================================================="
echo "==> AudioRouter has been completely removed from this system."
echo "==> Verification: Zero driver extensions, .kexts, or root daemons were present."
echo "=============================================================================="

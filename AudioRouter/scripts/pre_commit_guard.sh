#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
REPO_ROOT=$(git rev-parse --show-toplevel)
cd "$REPO_ROOT"

RUN_ALL=0
if [ "$#" -gt 0 ]; then
    case "$1" in
        --all)
            RUN_ALL=1
            ;;
        *)
            echo "Usage: $0 [--all]" >&2
            exit 2
            ;;
    esac
fi

# 1. Swift format lint
if [ "$RUN_ALL" -eq 1 ]; then
    echo "==> Linting all Swift sources and tests under AudioRouter/..."
    swift format lint --configuration AudioRouter/.swift-format -r AudioRouter/Sources AudioRouter/Tests
else
    STAGED_SWIFT_FILES=()
    while IFS= read -r -d '' file; do
        if [[ "$file" == *.swift ]]; then
            STAGED_SWIFT_FILES+=("$file")
        fi
    done < <(git diff --cached --name-only -z --diff-filter=ACMR -- 'AudioRouter/')

    if [ "${#STAGED_SWIFT_FILES[@]}" -gt 0 ]; then
        echo "==> Linting ${#STAGED_SWIFT_FILES[@]} staged Swift file(s) under AudioRouter/..."
        swift format lint --configuration AudioRouter/.swift-format "${STAGED_SWIFT_FILES[@]}"
    else
        echo "==> No staged Swift files under AudioRouter/; skipping swift format lint."
    fi
fi

# 2. Entitlements guard: forbid com.apple.security.get-task-allow
ENTITLEMENTS_FILE="AudioRouter/Packaging/AudioRouter.entitlements"
if [ ! -f "$ENTITLEMENTS_FILE" ]; then
    echo "[-] Error: Missing entitlements file at $ENTITLEMENTS_FILE" >&2
    exit 1
fi
if grep -q "get-task-allow" "$ENTITLEMENTS_FILE"; then
    echo "[-] Security Violation: $ENTITLEMENTS_FILE must NOT contain get-task-allow." >&2
    exit 1
fi
echo "[+] Entitlements guard passed ($ENTITLEMENTS_FILE)."

# 3. Safari Extension manifest privacy guard
MANIFEST_FILE="SafariExtension/manifest.json"
if [ ! -f "$MANIFEST_FILE" ]; then
    echo "[-] Error: Missing Safari manifest at $MANIFEST_FILE" >&2
    exit 1
fi

python3 - "$MANIFEST_FILE" << 'PYEOF'
import json
import sys

manifest_path = sys.argv[1]
with open(manifest_path, "r", encoding="utf-8") as f:
    data = json.load(f)

errors = []
if data.get("permissions") != ["tabs"]:
    errors.append(f'permissions must be ["tabs"], got {data.get("permissions")!r}')

forbidden_keys = (
    "host_permissions",
    "optional_host_permissions",
    "optional_permissions",
    "content_scripts",
)
for key in forbidden_keys:
    if key in data:
        errors.append(f"forbidden key present: {key!r}")

if errors:
    for err in errors:
        print(f"[-] Safari manifest privacy violation in {manifest_path}: {err}", file=sys.stderr)
    sys.exit(1)

print(f"[+] Safari manifest privacy guard passed ({manifest_path}).")
PYEOF

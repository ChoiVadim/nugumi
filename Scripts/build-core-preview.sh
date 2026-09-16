#!/usr/bin/env bash
set -euo pipefail

# Local preview only. Prepare ToolAgent with prepare-tool-agent-runtime.sh;
# SKIP_BUILD=1 repackages a coordinated Debug build without invoking SwiftPM.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT/dist/Gizmate Core Preview.app"
BUILD_DIR="$ROOT/.build/debug"
DATA_ROOT="$ROOT/.build/core-preview-data"
CREDENTIAL_ROOT="${GIZMATE_CREDENTIAL_ROOT:-$HOME/Library/Application Support/Gizmate}"
AGENT_RUNTIME="$ROOT/.build/tool-agent-runtime/arm64"
WORKER_RUNTIME="$ROOT/.build/tool-worker-runtime/arm64"

fail() { echo "core preview: $*" >&2; exit 1; }
[ "$(/usr/bin/uname -m)" = arm64 ] || fail "the packaged runtime requires an arm64 host"
case "$CREDENTIAL_ROOT" in /*) ;; *) fail "GIZMATE_CREDENTIAL_ROOT must be absolute" ;; esac
[ "$CREDENTIAL_ROOT" != / ] || fail "the credential directory cannot be the filesystem root"

cd "$ROOT"
if [ "${SKIP_BUILD:-0}" != 1 ]; then
    swift build -c debug
fi
for item in Gizmate GizmateToolWorker gizmo Gizmate_Gizmate.bundle Gizmate_GizmateToolWorker.bundle; do
    [ -e "$BUILD_DIR/$item" ] || fail "missing Debug product: $item"
done
for item in node package.json runtime.json dist/core-agent-service.mjs node_modules; do
    [ -e "$AGENT_RUNTIME/$item" ] || fail "run Scripts/prepare-tool-agent-runtime.sh first ($item missing)"
done

SPARKLE=""
for candidate in \
    "$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
    "$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos/Sparkle.framework"; do
    if [ -d "$candidate" ]; then SPARKLE="$candidate"; break; fi
done
[ -n "$SPARKLE" ] || fail "resolved Sparkle framework is missing"

# A worktree may reuse the original checkout's already prepared Python cache.
# Only runtime files are copied; neither tool data nor credential files are read.
if [ ! -f "$WORKER_RUNTIME/runtime.json" ]; then
    COMMON_GIT_DIR="$(git rev-parse --path-format=absolute --git-common-dir)"
    CACHED_WORKER="$(dirname "$COMMON_GIT_DIR")/.build/tool-worker-runtime/arm64"
    if [ -f "$CACHED_WORKER/runtime.json" ]; then WORKER_RUNTIME="$CACHED_WORKER"; fi
fi

mkdir -p "$ROOT/.build" "$ROOT/dist" "$DATA_ROOT"
STAGING="$(mktemp -d "$ROOT/.build/core-preview-package.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
STAGED_APP="$STAGING/Gizmate Core Preview.app"
CONTENTS="$STAGED_APP/Contents"
RESOURCES="$CONTENTS/Resources"
WORKER="$CONTENTS/XPCServices/GizmateToolWorker.xpc"
WORKER_CONTENTS="$WORKER/Contents"
WORKER_RESOURCES="$WORKER_CONTENTS/Resources"
AGENT_RESOURCES="$RESOURCES/ToolAgent"
NODE="$CONTENTS/Helpers/ToolAgentNode"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Helpers" "$CONTENTS/Frameworks" \
    "$AGENT_RESOURCES" "$WORKER_CONTENTS/MacOS" "$WORKER_RESOURCES"
cp "$BUILD_DIR/Gizmate" "$CONTENTS/MacOS/Gizmate"
cp "$BUILD_DIR/gizmo" "$CONTENTS/MacOS/gizmo"
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
/usr/bin/ditto "$BUILD_DIR/Gizmate_Gizmate.bundle" "$RESOURCES/Gizmate_Gizmate.bundle"
/usr/bin/ditto "$SPARKLE" "$CONTENTS/Frameworks/Sparkle.framework"

PLIST="$CONTENTS/Info.plist"
/usr/bin/plutil -replace CFBundleIdentifier -string com.gizmate.core-preview "$PLIST"
/usr/bin/plutil -replace CFBundleName -string "Gizmate Core Preview" "$PLIST"
/usr/bin/plutil -insert CFBundleDisplayName -string "Gizmate Core Preview" "$PLIST"
/usr/bin/plutil -insert GizmateDevelopmentDataRoot -string "$DATA_ROOT" "$PLIST"
/usr/bin/plutil -insert GizmateDevelopmentCredentialRoot -string "$CREDENTIAL_ROOT" "$PLIST"
/usr/bin/plutil -remove GizmatePostHogAPIKey "$PLIST"
/usr/bin/plutil -replace SUEnableAutomaticChecks -bool false "$PLIST"
/usr/bin/plutil -remove SUFeedURL "$PLIST"

cp "$AGENT_RUNTIME/node" "$NODE"
cp "$AGENT_RUNTIME/package.json" "$AGENT_RUNTIME/runtime.json" "$AGENT_RESOURCES/"
/usr/bin/ditto "$AGENT_RUNTIME/dist" "$AGENT_RESOURCES/dist"
/usr/bin/ditto "$AGENT_RUNTIME/node_modules" "$AGENT_RESOURCES/node_modules"
cp "$ROOT/Resources/GizmateToolWorker-Info.plist" "$WORKER_CONTENTS/Info.plist"
cp "$BUILD_DIR/GizmateToolWorker" "$WORKER_CONTENTS/MacOS/GizmateToolWorker"
/usr/bin/ditto "$BUILD_DIR/Gizmate_GizmateToolWorker.bundle" "$WORKER_RESOURCES/Gizmate_GizmateToolWorker.bundle"

sign_runtime_files() {
    local directory="$1" skip="${2:-}"
    while IFS= read -r -d '' runtime_file; do
        if [ "$runtime_file" != "$skip" ] && /usr/bin/file -b "$runtime_file" | /usr/bin/grep -q '^Mach-O'; then
            /usr/bin/codesign --force --sign - --options runtime "$runtime_file"
        fi
    done < <(/usr/bin/find "$directory" -type f -print0)
}

refresh_digest() {
    local manifest="$1" key="$2" executable="$3" digest
    digest="$(/usr/bin/shasum -a 256 "$executable" | /usr/bin/awk '{print $1}')"
    /usr/bin/jq -cS --arg key "$key" --arg digest "$digest" '.[$key] = $digest' \
        "$manifest" >"$manifest.tmp"
    mv "$manifest.tmp" "$manifest"
}

/usr/bin/xattr -cr "$STAGED_APP"
if [ -f "$WORKER_RUNTIME/runtime.json" ] && [ -d "$WORKER_RUNTIME/site-packages" ] && \
    [ -x "$WORKER_RUNTIME/python/cpython-3.12.11-macos-aarch64-none/bin/python3.12" ]; then
    /usr/bin/ditto "$WORKER_RUNTIME" "$WORKER_RESOURCES/Runtime"
    PYTHON="$WORKER_RESOURCES/Runtime/python/cpython-3.12.11-macos-aarch64-none/bin/python3.12"
    /usr/bin/jq -n '{"com.apple.security.app-sandbox":true,"com.apple.security.inherit":true,
        "com.apple.security.cs.disable-library-validation":true}' |
        /usr/bin/plutil -convert xml1 -o "$STAGING/python-entitlements.plist" -
    sign_runtime_files "$WORKER_RESOURCES/Runtime" "$PYTHON"
    /usr/bin/codesign --force --sign - --options runtime \
        --entitlements "$STAGING/python-entitlements.plist" "$PYTHON"
    refresh_digest "$WORKER_RESOURCES/Runtime/runtime.json" pythonSHA256 "$PYTHON"
else
    echo "core preview: no cached Python runtime; legacy Python worker execution is unavailable" >&2
fi

sign_runtime_files "$AGENT_RESOURCES/node_modules"
/usr/bin/jq -n '{"com.apple.security.cs.allow-jit":true,"com.apple.security.cs.disable-library-validation":true}' |
    /usr/bin/plutil -convert xml1 -o "$STAGING/node-entitlements.plist" -
/usr/bin/codesign --force --sign - --options runtime --entitlements "$STAGING/node-entitlements.plist" "$NODE"
refresh_digest "$AGENT_RESOURCES/runtime.json" nodeSHA256 "$NODE"
/usr/bin/codesign --force --sign - --options runtime "$WORKER_CONTENTS/MacOS/GizmateToolWorker"
/usr/bin/codesign --force --sign - --options runtime "$CONTENTS/MacOS/gizmo"
/usr/bin/codesign --force --sign - --options runtime \
    --entitlements "$ROOT/Resources/GizmateToolWorker.entitlements" "$WORKER"

SPARKLE_B="$CONTENTS/Frameworks/Sparkle.framework/Versions/B"
for component in "$SPARKLE_B/XPCServices/Downloader.xpc" "$SPARKLE_B/XPCServices/Installer.xpc" \
    "$SPARKLE_B/Updater.app" "$SPARKLE_B/Autoupdate"; do
    if [ -e "$component" ]; then /usr/bin/codesign --force --sign - --options runtime "$component"; fi
done
/usr/bin/codesign --force --sign - --options runtime "$CONTENTS/Frameworks/Sparkle.framework"
if ! /usr/bin/otool -l "$CONTENTS/MacOS/Gizmate" | /usr/bin/grep -F '@executable_path/../Frameworks' >/dev/null; then
    /usr/bin/install_name_tool -add_rpath '@executable_path/../Frameworks' "$CONTENTS/MacOS/Gizmate"
fi
/usr/bin/codesign --force --sign - --options runtime --entitlements "$ROOT/Resources/Gizmate.entitlements" \
    --requirements '=designated => identifier "com.gizmate.core-preview"' "$STAGED_APP"
/usr/bin/codesign --verify --deep --strict "$STAGED_APP"
[ -f "$RESOURCES/Gizmate_Gizmate.bundle/logo.png" ] || fail "app resources are incomplete"
[ -f "$WORKER_RESOURCES/Gizmate_GizmateToolWorker.bundle/tool_worker_probe.py" ] || fail "worker resources are incomplete"

# Only the generated app bundle is replaced; the preview data directory persists.
rm -rf "$APP_DIR"
mv "$STAGED_APP" "$APP_DIR"
echo "Built $APP_DIR"

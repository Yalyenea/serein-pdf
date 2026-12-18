#!/usr/bin/env bash
# Build an optimized Serein.app bundle under build/Serein.app.
# Usage: Scripts/make-app.sh [output-dir] [release|local]

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT_DIR="${1:-$PROJECT_ROOT/build}"
BUILD_MODE="${2:-release}"
APP_NAME="Serein"
APP_BUNDLE="$OUTPUT_DIR/$APP_NAME.app"
CODESIGN_IDENTITY="${SEREIN_CODESIGN_IDENTITY:-Serein Local Code Signing}"

cd "$PROJECT_ROOT"

SWIFT_BUILD_ARGS=(-c release --disable-sandbox)
case "$BUILD_MODE" in
    release) ;;
    local)
        # Keep -O and Release behavior, but rebuild only changed files locally.
        # Separate caches prevent these flags from invalidating release builds.
        # The native driver supplies the per-file dependency maps this mode needs.
        SWIFT_BUILD_ARGS+=(--build-system native --scratch-path "$PROJECT_ROOT/.build/install"
            -Xswiftc -no-whole-module-optimization -Xswiftc -incremental -Xswiftc -enable-batch-mode)
        ;;
    *)
        echo "error: unknown build mode '$BUILD_MODE'; use release or local" >&2
        exit 1
        ;;
esac

echo "==> swift build -c release ($BUILD_MODE)"
./Scripts/swift-app.sh build "${SWIFT_BUILD_ARGS[@]}"

BIN_PATH="$(./Scripts/swift-app.sh build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)"
EXECUTABLE="$BIN_PATH/$APP_NAME"

if [[ ! -x "$EXECUTABLE" ]]; then
    echo "error: built executable not found at $EXECUTABLE" >&2
    exit 1
fi

echo "==> assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$PROJECT_ROOT/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$PROJECT_ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

ICON_SRC="$PROJECT_ROOT/Resources/AppIcon.icns"
if [[ ! -f "$ICON_SRC" ]]; then
    echo "==> generating AppIcon.icns"
    "$PROJECT_ROOT/Scripts/make-icon.sh"
fi
cp "$ICON_SRC" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

if [[ -d "$PROJECT_ROOT/Resources/Assets.xcassets" ]]; then
    echo "==> compiling Assets.xcassets"
    actool --compile "$APP_BUNDLE/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 "$PROJECT_ROOT/Resources/Assets.xcassets" >/dev/null
fi

if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
    echo "==> using ad-hoc code signing"
else
    echo "==> ensuring local signing identity"
    "$PROJECT_ROOT/Scripts/ensure-local-codesign-identity.sh" "$CODESIGN_IDENTITY"
fi

echo "==> signing with $CODESIGN_IDENTITY"
codesign --force --sign "$CODESIGN_IDENTITY" --timestamp=none "$APP_BUNDLE" >/dev/null

echo "built: $APP_BUNDLE"

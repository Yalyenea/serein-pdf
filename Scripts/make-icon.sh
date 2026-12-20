#!/usr/bin/env bash
# Generate Resources/AppIcon.png, Resources/AppIcon.icns, and Website/assets/app-icon.png
# directly from the vector source Resources/AppIcon.svg.
# Requires: inkscape, iconutil (macOS built-in)

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_SVG="$PROJECT_ROOT/Resources/AppIcon.svg"
OUT_PNG="$PROJECT_ROOT/Resources/AppIcon.png"
OUT_ICNS="$PROJECT_ROOT/Resources/AppIcon.icns"
OUT_WEB_PNG="$PROJECT_ROOT/Website/assets/app-icon.png"
ICONSET_DIR="$PROJECT_ROOT/Resources/AppIcon.iconset"

if [[ ! -f "$SOURCE_SVG" ]]; then
    echo "error: missing vector source icon at $SOURCE_SVG" >&2
    exit 1
fi

if ! command -v inkscape >/dev/null 2>&1; then
    echo "error: inkscape is required to rasterize $SOURCE_SVG (install via: brew install --cask inkscape)" >&2
    exit 1
fi

rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

# Rasterize each iconset size directly from SVG in a single Inkscape shell invocation
# so every resolution from 16x16 to 1024x1024 stays crisp without bitmap downscaling.
ACTIONS="file-open:$SOURCE_SVG;"

# 1. Master 1024x1024 PNG (with macOS icon grid padding and subtle outer shadow)
ACTIONS+="export-area-page;export-type:png;export-width:1024;export-height:1024;export-filename:$OUT_PNG;export-do;"

# 2. All macOS iconset resolutions
declare -a SIZES=(
    "16 icon_16x16.png"
    "32 icon_16x16@2x.png"
    "32 icon_32x32.png"
    "64 icon_32x32@2x.png"
    "128 icon_128x128.png"
    "256 icon_128x128@2x.png"
    "256 icon_256x256.png"
    "512 icon_256x256@2x.png"
    "512 icon_512x512.png"
    "1024 icon_512x512@2x.png"
)

for entry in "${SIZES[@]}"; do
    size="${entry%% *}"
    name="${entry#* }"
    ACTIONS+="export-area-page;export-type:png;export-width:$size;export-height:$size;export-filename:$ICONSET_DIR/$name;export-do;"
done

inkscape --actions="$ACTIONS" 2>/dev/null

# 3. Website icon: export only the squircle tile (tight bounds, no macOS outer margin or shadow bleed)
inkscape "$SOURCE_SVG" \
    --export-id=icon-tile \
    --export-id-only \
    --export-type=png \
    --export-width=512 \
    --export-height=512 \
    --export-filename="$OUT_WEB_PNG" 2>/dev/null

iconutil -c icns "$ICONSET_DIR" -o "$OUT_ICNS"
rm -rf "$ICONSET_DIR"

echo "built: $OUT_PNG"
echo "built: $OUT_ICNS"
echo "built: $OUT_WEB_PNG"

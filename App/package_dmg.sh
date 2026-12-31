#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_BUNDLE="$ROOT/HelmetWallpaper.app"
DMG_OUT="$ROOT/HelmetWallpaper.dmg"
STAGE_DIR="$(mktemp -d /tmp/helmet_dmg_stage.XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

if [ ! -d "$APP_BUNDLE" ]; then
  "$ROOT/App/build.sh"
fi

echo "Préparation de l'image disque HelmetWallpaper.dmg..."
cp -R "$APP_BUNDLE" "$STAGE_DIR/HelmetWallpaper.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_OUT"
hdiutil create \
  -volname "Helmet Wallpaper 3D" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_OUT"

echo "DMG prêt : $DMG_OUT"
ls -lh "$DMG_OUT"

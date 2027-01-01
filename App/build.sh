#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_BUNDLE="$ROOT/HelmetWallpaper.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

sparkle=$(mktemp -d)
trap 'rm -rf "$sparkle"' EXIT
"$SCRIPT_DIR/sparkle.sh" "$sparkle"

echo "Building HelmetWallpaper.app (Pure Native SceneKit + Metal 3D)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR"

swiftc -O -target arm64-apple-macosx14.2 \
  -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  -framework SceneKit \
  -framework Metal \
  -framework MetalKit \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework AVFoundation \
  -framework Accelerate \
  -framework IOKit \
  -framework Carbon \
  "$ROOT/App/Sources/CharacterIcons.swift" \
  "$ROOT/App/Sources/SugarPopFlavors.swift" \
  "$ROOT/App/Sources/GlobalHotkeyManager.swift" \
  "$ROOT/App/Sources/DropReaction.swift" \
  "$ROOT/App/Sources/DropDetector.swift" \
  "$ROOT/App/Sources/AudioCaptureEngine.swift" \
  "$ROOT/App/Sources/HelmetSceneRenderer.swift" \
  "$ROOT/App/Sources/WallpaperWindowManager.swift" \
  "$ROOT/App/Sources/SettingsView.swift" \
  "$ROOT/App/Sources/Updates.swift" \
  "$ROOT/App/Sources/AppDelegate.swift" \
  "$ROOT/App/Sources/main.swift" \
  -o "$MACOS_DIR/HelmetWallpaper"

cp "$ROOT/App/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/App/Resources/Helmet3D.bin" "$RES_DIR/Helmet3D.bin"
if [ -f "$ROOT/App/Resources/SingerHelmet3D.bin" ]; then
  cp "$ROOT/App/Resources/SingerHelmet3D.bin" "$RES_DIR/SingerHelmet3D.bin"
fi
if [ -f "$ROOT/App/Resources/PoupouHelmet3D.bin" ]; then
  cp "$ROOT/App/Resources/PoupouHelmet3D.bin" "$RES_DIR/PoupouHelmet3D.bin"
fi
if [ -f "$ROOT/App/Resources/PopHelmet3D.bin" ]; then
  cp "$ROOT/App/Resources/PopHelmet3D.bin" "$RES_DIR/PopHelmet3D.bin"
fi
cp -R "$ROOT/App/Resources/Portraits" "$RES_DIR/"
cp "$ROOT/App/Resources/Studio.hdr" "$RES_DIR/Studio.hdr"
if [ -f "$ROOT/App/Resources/AppIcon.icns" ]; then
  cp "$ROOT/App/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi

framework="$CONTENTS/Frameworks/Sparkle.framework"
mkdir -p "$CONTENTS/Frameworks"
ditto "$sparkle/Sparkle.framework" "$framework"
cp "$sparkle/LICENSE" "$RES_DIR/Sparkle-LICENSE.txt"
# The app is not sandboxed and doesn't use Sparkle's optional XPC services.
for part in XPCServices Headers PrivateHeaders Modules; do
  rm -rf "$framework/$part" "$framework/Versions/B/$part"
done

# Stable local code signing keeps macOS audio permissions across rebuilds when
# a "HelmetWallpaper Local" certificate exists in Keychain (or HELMET_CODESIGN_ID is set).
DETECTED_SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'HelmetWallpaper Local' | awk -F'"' '{print $2}' || true)"
SIGN_IDENTITY="${HELMET_CODESIGN_ID:-${DETECTED_SIGN_ID:--}}"

if [ "$SIGN_IDENTITY" = "-" ]; then
  echo "Signing ad-hoc (tip: create a self-signed 'HelmetWallpaper Local' cert in Keychain to keep audio permission across rebuilds)."
else
  echo "Signing with stable identity: $SIGN_IDENTITY"
fi

sign=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" || "${HELMET_ARCHIVE:-0}" == 1 ]]; then
    sign+=(--options runtime)
    if [[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]]; then
        sign+=(--timestamp)
    fi
fi
for component in "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app" "$framework" "$APP_BUNDLE"; do
    codesign "${sign[@]}" "$component"
done
codesign --verify --deep --strict "$APP_BUNDLE"
echo "Done! Built and signed: $APP_BUNDLE"
ls -lh "$MACOS_DIR/HelmetWallpaper" "$RES_DIR/"

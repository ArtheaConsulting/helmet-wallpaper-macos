#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_BUNDLE="$ROOT/HelmetWallpaper.app"
TARGET="${DEPLOY_TARGET:-}"
DO_BUILD=0
SYNC_PREFS=0

for arg in "$@"; do
  case "$arg" in
    --build|-b)
      DO_BUILD=1
      ;;
    --with-prefs|-p)
      SYNC_PREFS=1
      ;;
    --help|-h)
      echo "Usage: ./App/deploy_remote.sh [--build] [--with-prefs] user@host"
      exit 0
      ;;
    *)
      TARGET="$arg"
      ;;
  esac
done

if [ -z "$TARGET" ]; then
  echo "Usage: ./App/deploy_remote.sh [--build] [--with-prefs] user@host"
  echo "Tip: or set DEPLOY_TARGET=user@host in your environment."
  exit 1
fi

if [ "$DO_BUILD" -eq 1 ] || [ ! -d "$APP_BUNDLE" ]; then
  "$ROOT/App/build.sh"
fi

echo "Déploiement de HelmetWallpaper.app vers $TARGET..."
ssh "$TARGET" 'pkill -x HelmetWallpaper 2>/dev/null || true'
rsync -az --delete --progress "$APP_BUNDLE/" "$TARGET:/Applications/HelmetWallpaper.app/"

if [ "$SYNC_PREFS" -eq 1 ]; then
  TMP_PLIST="/tmp/com.vianney.helmetwallpaper.export.plist"
  if defaults export com.vianney.helmetwallpaper "$TMP_PLIST" 2>/dev/null; then
    echo "Synchronisation des réglages et presets..."
    scp -q "$TMP_PLIST" "$TARGET:/tmp/com.vianney.helmetwallpaper.import.plist"
    ssh "$TARGET" 'defaults import com.vianney.helmetwallpaper /tmp/com.vianney.helmetwallpaper.import.plist && rm -f /tmp/com.vianney.helmetwallpaper.import.plist'
    rm -f "$TMP_PLIST"
  fi
fi

ssh "$TARGET" 'xattr -cr /Applications/HelmetWallpaper.app 2>/dev/null || true; open /Applications/HelmetWallpaper.app'
echo "Déployé et lancé sur $TARGET !"

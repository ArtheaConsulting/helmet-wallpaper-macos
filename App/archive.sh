#!/bin/zsh
# Xcode signs via the Apple account selected by team ID, including Sparkle helpers.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${HELMET_TEAM_ID:?Indiquez le Team ID de votre compte Apple Developer.}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
out="${1:?Indiquez un nouveau dossier de distribution.}"
mkdir "$out"
out="${out:A}"
archive="$out/HelmetWallpaper.xcarchive"
HELMET_ARCHIVE=1 HELMET_CODESIGN_ID=- ./App/build.sh
mkdir -p "$archive/Products/Applications"
ditto HelmetWallpaper.app "$archive/Products/Applications/HelmetWallpaper.app"
python3 - "$out" <<'PY'
import os, sys, plistlib, datetime
from pathlib import Path
out = Path(sys.argv[1])
team = os.environ["HELMET_TEAM_ID"]
info = plistlib.loads(Path("HelmetWallpaper.app/Contents/Info.plist").read_bytes())
app = {k: info[k] for k in ("CFBundleIdentifier", "CFBundleVersion", "CFBundleShortVersionString")}
app.update(ApplicationPath="Applications/HelmetWallpaper.app", Architectures=["arm64"], Team=team, SigningIdentity="-")
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
archive = dict(ArchiveVersion=2, ApplicationProperties=app, CreationDate=now, Name="HelmetWallpaper", SchemeName="HelmetWallpaper")
(out / "HelmetWallpaper.xcarchive/Info.plist").write_bytes(plistlib.dumps(archive))
options = dict(method="developer-id", destination="export", signingStyle="automatic", teamID=team)
(out / "options.plist").write_bytes(plistlib.dumps(options))
PY
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$out/options.plist" \
    -allowProvisioningUpdates -exportPath "$out/export"
app="$out/export/HelmetWallpaper.app"
codesign --verify --deep --strict "$app"
fw="$app/Contents/Frameworks/Sparkle.framework"
for component in "$app" "$fw" "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app"; do
    details=$(codesign -dvvv "$component" 2>&1)
    [[ "$details" == *"Authority=Developer ID Application:"* && "$details" == *"TeamIdentifier=$HELMET_TEAM_ID"* && "$details" == *"runtime)"* && "$details" == *"Timestamp="* ]] || {
        echo "Signature de distribution incomplète pour $component" >&2
        exit 1
    }
done

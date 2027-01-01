#!/bin/zsh
# Prepare a signed GitHub draft from a clean, pushed main. Publication remains manual.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=ArtheaConsulting/helmet-wallpaper-macos
version=$(plutil -extract CFBundleShortVersionString raw App/Resources/Info.plist)
build=$(plutil -extract CFBundleVersion raw App/Resources/Info.plist)
tag="v$version"
commit=$(git rev-parse HEAD)
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

check_source() {
    [[ "$(gh repo view --json nameWithOwner -q .nameWithOwner)" == "$repo" ]]
    [[ -z "$(git status --porcelain)" && "$(gh api "repos/$repo/commits/main" -q .sha)" == "$commit" ]] || {
        echo "Publiez le code sur main et vérifiez les changements locaux." >&2; exit 1
    }
    local last previous
    last=$(gh release view -R "$repo" --json tagName -q .tagName)
    previous=$(git show "${last}:App/Resources/Info.plist" | plutil -extract CFBundleVersion raw -)
    [[ "$last" != "$tag" && "$previous" == <-> && "$build" == <-> && "$build" -gt "$previous" ]] || {
        echo "Augmentez la version et le numéro de build." >&2; exit 1
    }
}
check_source
if [[ "${1:-}" == "--check" ]]; then exit 0; fi
if [[ "${1:-}" == "--resume" ]]; then
    work="${2:A}"
    [[ "$(cat "$work/commit")" == "$commit" ]]
else
    : "${HELMET_TEAM_ID:?Définissez HELMET_TEAM_ID pour la signature dans Xcode.}"
    work=$(mktemp -d /private/tmp/helmet-release.XXXXXXXX)
    echo "Dossier de publication $work"
    echo "$commit" > "$work/commit"
    git archive "$commit" -- App Tests | tar -xf - -C "$work"
    (
        cd "$work"
        ./Tests/run.sh
        ./App/archive.sh dist
        cd dist
        plutil -replace destination -string upload -o upload.plist options.plist
        xcodebuild -exportArchive -archivePath "$PWD/HelmetWallpaper.xcarchive" \
            -exportOptionsPlist "$PWD/upload.plist" -allowProvisioningUpdates -exportPath "$PWD/submission"
    )
fi
(
    cd "$work"
    archive="$PWD/dist/HelmetWallpaper.xcarchive"
    for attempt in {1..60}; do
        if [[ -d dist/notarized/HelmetWallpaper.app ]]; then break; fi
        if LC_ALL=C xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$PWD/dist/notarized" >check.log 2>&1; then break; fi
        if ! grep -qi 'is processing' check.log; then cat check.log; exit 1; fi
        sleep 30
    done
    if [[ ! -d dist/notarized/HelmetWallpaper.app ]]; then
        echo "Traitement Apple en cours. Reprenez avec ./App/release.sh --resume $work"
        exit 1
    fi
    # Keep the original build separate from the notarized export.
    mkdir -p package
    ditto dist/notarized/HelmetWallpaper.app package/HelmetWallpaper.app
    ditto App package/App
    cd package
    codesign --verify --deep --strict HelmetWallpaper.app
    xcrun stapler validate HelmetWallpaper.app
    spctl --assess --type execute --verbose=4 HelmetWallpaper.app
    ./App/package_dmg.sh
    hdiutil verify -quiet HelmetWallpaper.dmg
    ./App/appcast.sh
    swift ../Tests/VerifyUpdate.swift
)
check_source
cd "$work/package"
gh release create "$tag" HelmetWallpaper.dmg appcast.xml -R "$repo" --draft --target "$commit" \
    --title "Helmet Wallpaper 3D $version" --generate-notes
echo "Vérifiez les notes du brouillon puis publiez-le comme dernière version stable."

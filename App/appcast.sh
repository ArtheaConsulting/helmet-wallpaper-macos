#!/bin/zsh
# Sign the final (already stapled) image, then sign the exact feed GitHub serves.
set -euo pipefail
cd "$(dirname "$0")/.."
info="HelmetWallpaper.app/Contents/Info.plist"
account=com.vianney.helmetwallpaper
base=https://github.com/ArtheaConsulting/helmet-wallpaper-macos
version=$(plutil -extract CFBundleShortVersionString raw "$info")
build=$(plutil -extract CFBundleVersion raw "$info")
minimum=$(plutil -extract LSMinimumSystemVersion raw "$info")
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && "$build" == <-> && "$minimum" =~ '^[0-9.]+$' ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$account" ]]
[[ "$(plutil -extract SUFeedURL raw "$info")" == "$base/releases/latest/download/appcast.xml" ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
./App/sparkle.sh "$tmp"
if [[ "$("$tmp/bin/generate_keys" --account "$account" -p)" != "$(plutil -extract SUPublicEDKey raw "$info")" ]]; then
    echo "La clé de mise à jour du trousseau ne correspond pas à cette app." >&2
    exit 1
fi
sign=("$tmp/bin/sign_update" --account "$account")
signature=$("${sign[@]}" -p HelmetWallpaper.dmg)
"${sign[@]}" --verify HelmetWallpaper.dmg "$signature"
# Include release notes in the signed feed so Sparkle can show them offline.
description=""
notes="App/ReleaseNotes/$version.txt"
if [[ -s "$notes" ]]; then
    description=$(python3 - "$notes" <<'PYNOTES'
import html, pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").strip()
body = "".join("<p>" + html.escape(p) + "</p>" for p in text.split("\n\n"))
print("<description><![CDATA[" + body + "]]></description>")
PYNOTES
    )
fi
cat > "$tmp/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Helmet Wallpaper</title>
    <sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier>
    <language>fr</language>
    <item>
      <title>Helmet Wallpaper $version</title>
      $description
      <link>$base/releases/tag/v$version</link>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="$base/releases/download/v$version/HelmetWallpaper.dmg" length="$(stat -f %z HelmetWallpaper.dmg)" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
"${sign[@]}" "$tmp/appcast.xml"
"${sign[@]}" --verify "$tmp/appcast.xml"
mv "$tmp/appcast.xml" appcast.xml

#!/bin/zsh
# Fetch a pinned upstream binary. Verify the archive even on cache hits.
set -euo pipefail
version=2.11.2
digest=5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528
cache="$HOME/Library/Caches/com.vianney.helmetwallpaper/build"
archive="$cache/Sparkle-$version.tar.xz"
mkdir -p "$cache" "$1"
if [[ ! -f "$archive" ]]; then
    tmp=$(mktemp "$cache/download.XXXXXXXX")
    trap 'rm -f "$tmp"' EXIT
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$tmp"
    echo "$digest  $tmp" | shasum -a 256 -c -
    mv "$tmp" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
tar -xf "$archive" -C "$1" Sparkle.framework bin LICENSE

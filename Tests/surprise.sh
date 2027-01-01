#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
./App/sparkle.sh "$tmp"
sources=(App/Sources/*.swift)
swiftc -target arm64-apple-macosx14.2 -F "$tmp" -framework Sparkle -Xlinker -rpath -Xlinker "$tmp" \
    "${(@)sources:#App/Sources/main.swift}" Tests/SurpriseTests.swift -o "$tmp/surprise"
"$tmp/surprise"

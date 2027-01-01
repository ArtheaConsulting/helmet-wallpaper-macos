#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/audio-tests"; rmdir "$tmp"' EXIT
swiftc -O -target arm64-apple-macosx14.2 \
  App/Sources/AudioCaptureEngine.swift App/Sources/DropDetector.swift App/Sources/DropReaction.swift \
  Tests/EarTests.swift Tests/ReactionTests.swift Tests/main.swift -o "$tmp/audio-tests"
"$tmp/audio-tests" "$@"

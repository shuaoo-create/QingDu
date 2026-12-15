#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d "${TMPDIR:-/tmp}/qingdutest.XXXXXXXX")"
trap 'rm -rf "$out"' EXIT
flags=(-target arm64-apple-macos14.0 -swift-version 5 -parse-as-library)
xcrun swiftc "${flags[@]}" Sources/{FaceReader,Meter,Presence}.swift Tests/Checks.swift -o "$out/Checks"
"$out/Checks" "$@"
xcrun swiftc "${flags[@]}" -D OFFLINE_TEST Sources/{Camera,FaceReader,Meter,Model,Panel,Presence,Theme}.swift Tests/Display.swift -o "$out/Display"
mkdir -p build/preview
"$out/Display" build/preview
xcrun swiftc "${flags[@]}" Sources/{Meter,Presence,Model}.swift Tests/Flow.swift -o "$out/Flow"
"$out/Flow"
xcrun swiftc "${flags[@]}" Sources/{Meter,Diary}.swift Tests/DiaryChecks.swift -o "$out/DiaryChecks"
"$out/DiaryChecks" "$out/diary" "$PWD/Resources/Daily.html"

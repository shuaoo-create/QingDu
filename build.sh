#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-$PWD/build}"
mkdir -p "$out"
target="$out/晴度.app"
stage="$(mktemp -d "${TMPDIR:-/tmp}/qingdu.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$target"
if [ -f "$app/Contents/Info.plist" ] && [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = "local.qingdu.menubar" ]; then
  :
elif [ -e "$app" ]; then
  echo '目标位置已有其他同名文件。' >&2
  exit 1
fi
app="$stage/晴度.app"
mkdir -p "$app/Contents"
cp Resources/Info.plist "$app/Contents/Info.plist"
mkdir -p "$out/AppIcon.iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
flags=(-target arm64-apple-macos14.0 -swift-version 5 -parse-as-library)
xcrun swiftc "${flags[@]}" Sources/Meter.swift Sources/Theme.swift Tools/Icon.swift -o "$out/Icon"
"$out/Icon" "$out/AppIcon.iconset"
iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$out/AppIcon.iconset"
cp Resources/Daily.html "$app/Contents/Resources/Daily.html"
plutil -lint "$app/Contents/Info.plist" Resources/Sandbox.plist
xcrun swiftc "${flags[@]}" -O -whole-module-optimization Sources/*.swift -o "$out/QingDu"
cp "$out/QingDu" "$app/Contents/MacOS/"

codesign --force --sign - --options runtime --timestamp=none --entitlements Resources/Sandbox.plist "$app"
codesign --verify --strict --deep --verbose=2 "$app"
ditto --noextattr --norsrc "$app" "$target"
codesign --verify --deep --verbose=2 "$target"
echo "$target"

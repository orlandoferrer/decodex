#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
stage=$(mktemp -d build/decodex.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Decodex.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/Decodex.iconset"
cp macos/Info.plist "$app/Contents/"
cp decodex.sh "$app/Contents/Resources/"
xcrun swiftc -parse-as-library macos/Icon.swift -o "$stage/icon"
"$stage/icon" "$stage/Decodex.iconset"
iconutil -c icns "$stage/Decodex.iconset" -o "$app/Contents/Resources/Decodex.icns"
xcrun swiftc -O -target "$(uname -m)-apple-macosx14.0" macos/Decodex.swift macos/Engine.swift -o "$app/Contents/MacOS/Decodex"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
rm -rf build/Decodex.app
mv "$app" build/
echo "Built $PWD/build/Decodex.app"

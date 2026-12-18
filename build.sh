#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="dist/Token Dot.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/TokenDot.iconset
swiftc -target "$(uname -m)-apple-macos14.0" -O -whole-module-optimization Sources/*.swift -o .build/TokenDot
swift Scripts/Icon.swift .build/TokenDot.iconset
iconutil -c icns .build/TokenDot.iconset -o "$app/Contents/Resources/TokenDot.icns"
cp assets/Info.plist "$app/Contents/Info.plist"
cp .build/TokenDot "$app/Contents/MacOS/TokenDot"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"

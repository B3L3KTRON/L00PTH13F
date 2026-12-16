#!/bin/bash
# Baut L00PTH13F.app (Apple Silicon) aus dem Swift-Package.
#   ./scripts/build_app.sh          -> build/L00PTH13F.app
#   ./scripts/build_app.sh --zip    -> zusätzlich build/L00PTH13F.zip
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/L00PTH13F.app
echo "▸ C-Kern testen"
mkdir -p build
clang -O2 -std=gnu99 -Wall -ISources/TLCore/include Tests/c/test_core.c Sources/TLCore/tl_core.c -lm -o build/test_core
./build/test_core

echo "▸ swift build (release, arm64)"
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/L00PTH13F"

echo "▸ App-Bundle bauen"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/L00PTH13F"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" || true

echo "▸ Ad-hoc signieren"
codesign --force --deep --sign - "$APP"

if [ "${1:-}" = "--zip" ]; then
  ditto -c -k --keepParent "$APP" build/L00PTH13F.zip
  echo "✓ build/L00PTH13F.zip"
fi
echo "✓ $APP"

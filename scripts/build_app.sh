#!/bin/bash
# Baut L00PTH13F.app aus dem Swift-Package (Standard: Architektur dieses Macs).
#   ./scripts/build_app.sh          -> build/L00PTH13F.app
#   ./scripts/build_app.sh --zip    -> zusätzlich build/L00PTH13F.zip
#   ./scripts/build_app.sh --universal --zip   -> Universal Binary (CI)
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/L00PTH13F.app
echo "▸ C-Kern testen"
mkdir -p build
C="Sources/TLCore/tl_core.c Sources/TLCore/tl_engine.c Sources/TLCore/tl_extra.c"
for t in core engine extra; do
  clang -O2 -std=gnu99 -Wall -ISources/TLCore/include Tests/c/test_$t.c $C -lm -o build/test_$t
  ./build/test_$t
done

# KI-Stems testen, falls das Modell vorliegt (CI lädt es aus dem Release "models")
MODEL=build/models/ggml-model-htdemucs-4s-f16.bin
if [ -f "$MODEL" ]; then
  echo "▸ KI-Stems (demucs.cpp) testen"
  D=Sources/DemucsC
  clang++ -std=c++17 -O3 -DNDEBUG -DEIGEN_USE_BLAS -I$D/vendor/eigen -I$D/demucs -I$D/include -I$D \
    $D/demucs/*.cpp $D/tl_demucs.cpp Tests/c/test_demucs.cpp -framework Accelerate -o build/test_demucs
  ./build/test_demucs "$MODEL"
fi

# --universal: Apple Silicon + Intel (braucht Xcode, z. B. auf dem CI-Runner)
ARCHS=(--arch "$(uname -m)")
for a in "$@"; do
  if [ "$a" = "--universal" ]; then ARCHS=(--arch arm64 --arch x86_64); fi
done
echo "▸ swift build (release, ${ARCHS[*]})"
swift build -c release "${ARCHS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)/L00PTH13F"
lipo -info "$BIN"

echo "▸ App-Bundle bauen"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/L00PTH13F"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" || true
[ -d Resources/Fonts ] && cp -R Resources/Fonts "$APP/Contents/Resources/Fonts" || true

echo "▸ Ad-hoc signieren"
codesign --force --deep --sign - "$APP"

if [[ " $* " == *" --zip "* ]]; then
  ditto -c -k --keepParent "$APP" build/L00PTH13F.zip
  echo "✓ build/L00PTH13F.zip"
fi
echo "✓ $APP"

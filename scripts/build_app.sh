#!/bin/bash
# Builds "Voice to MIDI.app" (Apple Silicon + Intel) and zips it. Runs on macOS.
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN_DIR="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP="build/Voice to MIDI.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/VoiceToMIDI" "$APP/Contents/MacOS/VoiceToMIDI"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# App icon from the 1024px PNG
ICONSET="build/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature (no paid Apple developer account needed)
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"
lipo -info "$APP/Contents/MacOS/VoiceToMIDI"

ditto -c -k --keepParent "$APP" "build/Voice-to-MIDI.zip"
echo "Built build/Voice-to-MIDI.zip"

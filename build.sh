#!/bin/bash
# Build PulseClick.app into ./build. Does not install anywhere else.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="$(xcrun --show-sdk-path)"
BUILD="$ROOT/build"
APP="$BUILD/PulseClick.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RES="$CONTENTS/Resources"
ICONSET="$BUILD/AppIcon.iconset"
SRC_ICON="$ROOT/Resources/AppIcon.png"

echo "SDK: $SDK"
rm -rf "$APP" "$ICONSET"
mkdir -p "$MACOS" "$RES/Examples" "$ICONSET"

if [[ -f "$SRC_ICON" ]]; then
  for spec in "16:icon_16x16.png" "32:icon_16x16@2x.png" "32:icon_32x32.png" "64:icon_32x32@2x.png" "128:icon_128x128.png" "256:icon_128x128@2x.png" "256:icon_256x256.png" "512:icon_256x256@2x.png" "512:icon_512x512.png" "1024:icon_512x512@2x.png"; do
    size="${spec%%:*}"
    name="${spec##*:}"
    sips -z "$size" "$size" "$SRC_ICON" --out "$ICONSET/$name" >/dev/null
  done
  iconutil --convert icns --output "$RES/AppIcon.icns" "$ICONSET"
fi

echo "Compiling PulseClick…"
swiftc -parse-as-library -O -swift-version 5 \
  -target arm64-apple-macos13.0 \
  -sdk "$SDK" \
  -framework SwiftUI \
  -framework AppKit \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework Combine \
  -o "$MACOS/PulseClick" \
  "$ROOT"/Sources/*.swift

cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Examples/"*.click "$RES/Examples/"

# Ad-hoc sign with a bundle-ID designated requirement. Default ad-hoc
# signing uses a per-build cdhash, so System Settings can show PulseClick
# as allowed while AXIsProcessTrusted() is still false after a rebuild.
if command -v codesign >/dev/null; then
  codesign --force --deep --sign - \
    --identifier com.pulseclick.app \
    --requirements '=designated => identifier "com.pulseclick.app"' \
    --entitlements "$ROOT/PulseClick.entitlements" \
    "$APP"
fi

echo
echo "Built $APP"
echo "Open with:  open \"$APP\""
echo "If Gatekeeper blocks it:  xattr -cr \"$APP\" && open \"$APP\""

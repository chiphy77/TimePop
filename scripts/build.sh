#!/bin/bash
# Build TimePop.app (universal: arm64 + x86_64) into ./build
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/TimePop.app"
rm -rf "$APP" build/obj
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj build/module-cache

for ARCH in arm64 x86_64; do
  swiftc -swift-version 5 -O -target "$ARCH-apple-macos14.0" \
    -module-cache-path "$PWD/build/module-cache" \
    -o "build/obj/TimePop-$ARCH" Sources/*.swift \
    -framework Cocoa -framework EventKit
done
lipo -create -output "$APP/Contents/MacOS/TimePop" build/obj/TimePop-arm64 build/obj/TimePop-x86_64

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/ko.lproj "$APP/Contents/Resources/"

# Ad-hoc signature (no Apple Developer account required)
codesign --force --sign - --identifier io.github.chiphy77.timepop "$APP"
echo "Built: $APP"

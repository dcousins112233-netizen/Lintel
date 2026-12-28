#!/bin/bash
# Makes "For GitHub/Lintel.zip", a copy of the app to share, for Apple silicon and Intel Macs.
# Doesn't touch the installed app.
set -euo pipefail
cd "$(dirname "$0")"
OUT="$PWD/For GitHub"; WORK="$PWD/build/package"; APP="$WORK/Lintel.app"
mkdir -p "$OUT/code" "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -swift-version 5 -O -wmo -target "$arch-apple-macos26.0" Sources/*.swift -o "$WORK/$arch" & PIDS+=($!)
done
for pid in "${PIDS[@]}"; do wait "$pid"; done
lipo -create "$WORK/arm64" "$WORK/x86_64" -output "$APP/Contents/MacOS/Lintel"
cp Info.plist "$APP/Contents/Info.plist"
cp build/work/Lintel.icns "$APP/Contents/Resources/Lintel.icns"
# The hardened runtime stops other programs from loading code into Lintel.
codesign --force --sign - --options runtime --entitlements Lintel.entitlements "$APP"
ditto -c -k --keepParent "$APP" "$OUT/Lintel.zip"
cp -R Sources Tests Tools Info.plist Lintel.entitlements build.sh package.sh test.sh README.md LICENSE .gitignore "$OUT/code/"
echo "Made $OUT/Lintel.zip"

#!/bin/bash
# Builds Lintel, installs it in Applications and launches it.
#   ./build.sh             build, install and launch
#   ./build.sh --pill      also preview the external-screen pill on this display
#   ./build.sh --charge    also play the charging animation once after launch
#   ./build.sh --login     also turn on opening at login
#   ./build.sh --no-launch build and install only
set -euo pipefail
cd "$(dirname "$0")"

LAUNCH=1; ARGS=()
for arg in "$@"; do
  case "$arg" in
    --pill) ARGS+=(-pillPreview YES) ;;
    --charge) ARGS+=(-chargePreview YES) ;;
    --login) ARGS+=(-openAtLogin YES) ;;
    --no-launch) LAUNCH=0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's Command Line Tools are needed. Install them with: xcode-select --install" >&2; exit 1
fi

APP="/Applications/Lintel.app"; WORK="$PWD/build/work"
TARGET="$(uname -m)-apple-macos26.0"
mkdir -p "$WORK"

# Never write over a different app that happens to share the name.
if [[ -e "$APP" && "$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "local.lintel.island" ]]; then
  echo "$APP belongs to another app, so nothing was changed." >&2; exit 1
fi

# The icon only needs redrawing when its source changes; it builds alongside the app.
ICON_PID=""
ICNS="$WORK/Lintel.icns"
if [[ ! -f "$ICNS" || Tools/main.swift -nt "$ICNS" || Sources/Glyph.swift -nt "$ICNS" ]]; then
  ( swiftc -swift-version 5 -target "$TARGET" Tools/main.swift Sources/Glyph.swift -o "$WORK/icon"
    "$WORK/icon" "$WORK/Lintel.iconset"
    iconutil -c icns "$WORK/Lintel.iconset" -o "$ICNS" ) & ICON_PID=$!
fi
swiftc -swift-version 5 -O -wmo -target "$TARGET" Sources/*.swift -o "$WORK/Lintel"
if [[ -n "$ICON_PID" ]]; then wait "$ICON_PID"; fi

# Stop only the installed copy.
pkill -f "^$APP/Contents/MacOS/Lintel" 2>/dev/null && sleep 0.5 || true

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$WORK/Lintel" "$APP/Contents/MacOS/Lintel"
cp Info.plist "$APP/Contents/Info.plist"
cp "$ICNS" "$APP/Contents/Resources/Lintel.icns"
# The hardened runtime stops other programs from loading code into Lintel.
codesign --force --sign - --options runtime --entitlements Lintel.entitlements "$APP"
echo "Built $APP"

if [[ $LAUNCH == 1 ]]; then open -n "$APP" --args ${ARGS[@]+"${ARGS[@]}"}; fi

#!/bin/bash
# Build DisplayDeck, bundle it, sign it, install to /Applications and relaunch.
# Personal settings come from local.conf (see local.conf.example).
# OPEN=0 ./deploy.sh installs without launching.
set -euo pipefail
cd "$(dirname "$0")"
if [ -f local.conf ]; then . ./local.conf; fi

APP="DisplayDeck"
DEST="/Applications/$APP.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
BUNDLE_ID="${BUNDLE_ID:-com.example.displaydeck}"

swift build -c release
BIN=".build/release/$APP"

STAGE="build/$APP.app"
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$BIN" "$STAGE/Contents/MacOS/$APP"
cp Info.plist "$STAGE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$STAGE/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"

codesign --force --sign "$SIGN_IDENTITY" "$STAGE"

killall "$APP" 2>/dev/null || true
sleep 1
rm -rf "$DEST"
cp -R "$STAGE" "$DEST"
if [ "${OPEN:-1}" = 1 ]; then open "$DEST"; fi
echo "Installed $APP $(date '+%Y-%m-%d %H:%M:%S')"

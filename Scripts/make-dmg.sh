#!/bin/bash
# Scripts/make-dmg.sh — packages Transcoder.app into a polished drag-to-
# Applications DMG (big icons, custom background) via create-dmg. Run after
# Scripts/build-app.sh (or after signing, to repackage the stapled app —
# see sign-and-notarize.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Transcoder"
STAGE_DIR=".build/app-stage"
APP_BUNDLE="$STAGE_DIR/$APP_NAME.app"
DMG_PATH=".build/$APP_NAME.dmg"

if [ ! -d "$APP_BUNDLE" ]; then
  echo "error: $APP_BUNDLE not found -- run Scripts/build-app.sh first" >&2
  exit 1
fi
if ! command -v create-dmg >/dev/null 2>&1; then
  echo "error: create-dmg not found -- install with 'brew install create-dmg'" >&2
  exit 1
fi

rm -f "$DMG_PATH"

# create-dmg's Finder-automation step sometimes exits non-zero even on a
# successful build (a known upstream quirk) -- so don't let `set -e` kill
# the script on that alone; verify the DMG actually exists afterward.
create-dmg \
  --volname "$APP_NAME" \
  --volicon "Resources/AppIcon.icns" \
  --background "Packaging/dmg-background.png" \
  --window-pos 200 120 \
  --window-size 660 420 \
  --icon-size 128 \
  --icon "$APP_NAME.app" 180 200 \
  --hide-extension "$APP_NAME.app" \
  --app-drop-link 480 200 \
  --no-internet-enable \
  "$DMG_PATH" \
  "$STAGE_DIR" \
  || true

if [ ! -f "$DMG_PATH" ]; then
  echo "error: create-dmg did not produce $DMG_PATH" >&2
  exit 1
fi

echo "Built (unsigned) DMG: $DMG_PATH"

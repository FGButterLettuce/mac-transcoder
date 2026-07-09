#!/bin/bash
# Scripts/make-dmg.sh — packages Transcoder.app into a drag-to-Applications
# DMG. Run after Scripts/build-app.sh (or after signing, to repackage the
# stapled app — see sign-and-notarize.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Transcoder"
STAGE_DIR=".build/app-stage"
APP_BUNDLE="$STAGE_DIR/$APP_NAME.app"
DMG_STAGE=".build/dmg-stage"
DMG_PATH=".build/$APP_NAME.dmg"

if [ ! -d "$APP_BUNDLE" ]; then
  echo "error: $APP_BUNDLE not found -- run Scripts/build-app.sh first" >&2
  exit 1
fi

rm -rf "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"

hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"

echo "Built (unsigned) DMG: $DMG_PATH"

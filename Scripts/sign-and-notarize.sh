#!/bin/bash
# Scripts/sign-and-notarize.sh — signs, notarizes, and staples both the
# .app and the .dmg. Requires DEVELOPER_ID_IDENTITY and NOTARY_PROFILE env
# vars (see Packaging/ONE-TIME-SETUP.md) and must run after build-app.sh
# and make-dmg.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${DEVELOPER_ID_IDENTITY:?Set DEVELOPER_ID_IDENTITY to your 'Developer ID Application: Name (TEAMID)' identity -- see Packaging/ONE-TIME-SETUP.md}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to the keychain profile created via 'xcrun notarytool store-credentials' -- see Packaging/ONE-TIME-SETUP.md}"

APP_NAME="Transcoder"
STAGE_DIR=".build/app-stage"
APP_BUNDLE="$STAGE_DIR/$APP_NAME.app"
DMG_PATH=".build/$APP_NAME.dmg"
ZIP_PATH=".build/$APP_NAME.zip"

if [ ! -d "$APP_BUNDLE" ]; then
  echo "error: $APP_BUNDLE not found -- run Scripts/build-app.sh first" >&2
  exit 1
fi

echo "Signing embedded binaries..."
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$APP_BUNDLE/Contents/Resources/ffmpeg"
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$APP_BUNDLE/Contents/Resources/ffprobe"

echo "Signing app bundle..."
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$APP_BUNDLE"

echo "Verifying app signature..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "Notarizing app..."
rm -f "$ZIP_PATH"
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP_BUNDLE"

echo "Rebuilding DMG with stapled app..."
./Scripts/make-dmg.sh

echo "Signing DMG..."
codesign --force --sign "$DEVELOPER_ID_IDENTITY" "$DMG_PATH"

echo "Notarizing DMG..."
xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG_PATH"

echo "Verifying Gatekeeper acceptance..."
spctl -a -vv "$APP_BUNDLE"
spctl -a -t open --context context:primary-signature -v "$DMG_PATH"

echo "Done: $DMG_PATH is signed, notarized, and stapled."

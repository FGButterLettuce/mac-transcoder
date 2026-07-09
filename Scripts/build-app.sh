#!/bin/bash
# Scripts/build-app.sh — assembles an unsigned Transcoder.app from the
# swift build product + vendored ffmpeg/ffprobe. Run Scripts/sign-and-notarize.sh
# afterward to sign, notarize, and package it as a DMG.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Transcoder"
STAGE_DIR=".build/app-stage"
APP_BUNDLE="$STAGE_DIR/$APP_NAME.app"

BIN_PATH=$(swift build -c release --arch arm64 --show-bin-path)
swift build -c release --arch arm64

rm -rf "$STAGE_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH/TranscoderApp" "$APP_BUNDLE/Contents/MacOS/TranscoderApp"
cp Packaging/Info.plist "$APP_BUNDLE/Contents/Info.plist"
cp Resources/ffmpeg "$APP_BUNDLE/Contents/Resources/ffmpeg"
cp Resources/ffprobe "$APP_BUNDLE/Contents/Resources/ffprobe"
cp Resources/THIRD-PARTY-LICENSES.txt "$APP_BUNDLE/Contents/Resources/THIRD-PARTY-LICENSES.txt"
cp Resources/AppIcon.icns "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
chmod +x "$APP_BUNDLE/Contents/Resources/ffmpeg" "$APP_BUNDLE/Contents/Resources/ffprobe"

echo "Built (unsigned): $APP_BUNDLE"

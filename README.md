# Flixify

A tiny drag-and-drop macOS app that transcodes video into a format any device
can stream — hardware-accelerated H.264 via VideoToolbox, multichannel audio
downmixed to stereo, faststart MP4 output. Built as a companion to
[WatchTogether](https://github.com/FGButterLettuce/watchtogether), for
prepping videos before upload, but useful on its own for anyone who just
wants "make this video work everywhere" without opening a terminal.

Drop a file, watch the progress bar, get an MP4 next to the original.

## Install

Download the latest signed, notarized DMG from
[Releases](https://github.com/FGButterLettuce/mac-transcoder/releases/latest),
open it, and drag Flixify into Applications. No Gatekeeper warnings, no
`xattr` workarounds — it's properly notarized by Apple.

Requires Apple Silicon (arm64). ffmpeg and ffprobe are bundled inside the
app; nothing else to install.

## Why it exists

`ffmpeg -i input.mkv -c:v libx264 ...` works fine if you already have ffmpeg
installed and remember the flags. Flixify is that same operation as a
double-clickable app for people who don't want either.

## Building it yourself

```bash
swift build -c release --arch arm64
```

Packaging into a signed, notarized DMG requires a Developer ID Application
certificate and notarytool credentials — see
[`Packaging/ONE-TIME-SETUP.md`](Packaging/ONE-TIME-SETUP.md), then:

```bash
export DEVELOPER_ID_IDENTITY="Developer ID Application: <Name> (<TEAMID>)"
export NOTARY_PROFILE="notary-profile"
./Scripts/build-app.sh
./Scripts/make-dmg.sh
./Scripts/sign-and-notarize.sh
```

## License

The app itself has no license file yet (ask if you want to reuse it). The
bundled `ffmpeg`/`ffprobe` binaries are GPL-licensed — see
[`Resources/THIRD-PARTY-LICENSES.txt`](Resources/THIRD-PARTY-LICENSES.txt).

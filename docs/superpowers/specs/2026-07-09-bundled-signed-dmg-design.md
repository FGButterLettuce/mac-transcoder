# mac-transcoder: bundled, signed, notarized DMG

## Problem

mac-transcoder is a drag-and-drop macOS transcoder (SwiftUI, hardware H.264 via
VideoToolbox, native AAC encode, stereo downmix). Today it only runs as a bare
Swift Package executable and requires `ffmpeg`/`ffprobe` on `PATH` via
Homebrew. It needs to become something that can be handed to another person as
a DMG: double-click to install, double-click to run, no Homebrew, no Gatekeeper
warnings.

## Goals

- App finds `ffmpeg`/`ffprobe` bundled inside itself — no Homebrew dependency
  for end users.
- Ships as a real `.app` bundle, not a bare executable.
- Signed with a Developer ID Application certificate and notarized by Apple,
  so it opens with a plain double-click on someone else's Mac.
- Distributed as a DMG (drag-to-Applications style).
- Apple Silicon (arm64) only — all target recipients are on M-series Macs.
- Reproducible: a script can rebuild/re-release this later without redoing
  manual steps (aside from the one-time certificate/credential setup).

## Non-goals

- Intel/universal binary support.
- Mac App Store distribution (App Sandbox, App Store review, etc.) — this is
  direct/Developer ID distribution only.
- Auto-update mechanism (Sparkle or similar) — out of scope for this pass.
- GPL-licensed encoders (libx264/libx265/libfdk_aac) — the app only uses
  VideoToolbox (hardware) and native AAC, so an LGPL-only ffmpeg build is
  sufficient and avoids GPL redistribution obligations entirely.

## Design

### 1. ffmpeg/ffprobe vendoring

The Homebrew `ffmpeg`/`ffprobe` on this machine are dynamically linked against
~20+ Homebrew-managed dylibs (libx264, libvpx, etc. under
`/opt/homebrew/Cellar`). Copying them directly into the app bundle would fail
on a recipient's Mac with `dyld: Library not loaded` errors.

Instead: download static, self-contained arm64 builds from evermeet.cx
(LGPL-only build — no GPL encoders, matching what this app actually uses).
Commit them into the repo under `Resources/ffmpeg` and `Resources/ffprobe`,
pinned to a specific evermeet.cx build/version so releases are reproducible.
Do not fetch fresh binaries on every release build.

### 2. App bundle structure

No Xcode project. A shell script (`Scripts/release.sh`) assembles the bundle
by hand from the `swift build` product:

```
TranscoderApp.app/
  Contents/
    Info.plist
    MacOS/TranscoderApp        (swift build -c release --arch arm64 output)
    Resources/
      ffmpeg                   (vendored static binary)
      ffprobe                  (vendored static binary)
      AppIcon.icns
```

`Info.plist` needs at minimum: `CFBundleExecutable`, `CFBundleIdentifier`
(e.g. `com.fgbutterlettuce.mac-transcoder`), `CFBundleVersion`/
`CFBundleShortVersionString`, `LSMinimumSystemVersion` (matches
`Package.swift`'s `.macOS(.v13)`), `NSHighResolutionCapable`.

### 3. Code changes — `pickBin()`

Current (`Sources/ContentView.swift`):

```swift
let bundled = Bundle.main.bundlePath + "/Contents/MacOS/" + name
```

This is wrong on two counts: it points at `MacOS/` (binaries live in
`Resources/`), and it silently falls through to Homebrew paths with no error
if nothing is found — a regression from the previous friendly error message.

New behavior, in order:
1. `Bundle.main.resourcePath + "/" + name` — works once packaged as a real
   `.app` (this is the shipped path).
2. `/opt/homebrew/bin/<name>`, `/usr/local/bin/<name>` — dev convenience when
   running via `swift run`/bare executable, where `Bundle.main.resourcePath`
   won't resolve to anything useful.
3. If none exist: restore the original friendly failure — surface "ffmpeg not
   found" in the UI (`phase = .failed(...)`) rather than attempting to launch
   a nonexistent path and surfacing a raw process error.

### 4. Entitlements / Hardened Runtime

No App Sandbox — that's an App Store requirement, not needed for Developer ID
distribution, and would complicate the arbitrary file access + subprocess
launching this app already does. Hardened Runtime is required for
notarization and has no impact on this app's functionality (no unsigned
dylib loading, no JIT, no debugger-adjacent behavior).

### 5. Signing, notarization, DMG — `Scripts/release.sh`

```
swift build -c release --arch arm64
assemble .app (per §2)
codesign --options runtime --sign "Developer ID Application: ..." \
  Resources/ffmpeg Resources/ffprobe   # sign inner binaries first
codesign --options runtime --sign "Developer ID Application: ..." TranscoderApp.app
ditto -c -k --keepParent TranscoderApp.app TranscoderApp.zip
xcrun notarytool submit TranscoderApp.zip --keychain-profile <profile> --wait
xcrun stapler staple TranscoderApp.app
hdiutil create -volname "mac-transcoder" -srcfolder <staging-dir-with-app+Applications-symlink> \
  -ov -format UDZO TranscoderApp.dmg
codesign --sign "Developer ID Application: ..." TranscoderApp.dmg
xcrun notarytool submit TranscoderApp.dmg --keychain-profile <profile> --wait
xcrun stapler staple TranscoderApp.dmg
```

Both the `.app` and the `.dmg` get notarized and stapled, per Apple's
documented flow — covers Gatekeeper checking either the mounted app or the
disk image itself.

### 6. One-time prerequisites (manual, not scriptable)

- Generate a **Developer ID Application** certificate on
  developer.apple.com/account/resources/certificates (current keychain only
  has an "Apple Development" cert, which is for local device testing, not
  Developer ID distribution). Uses the existing Apple Developer Program
  membership.
- `xcrun notarytool store-credentials <profile>` — one-time keychain profile
  storing Team ID + an app-specific password (or App Store Connect API key),
  so `release.sh` can submit for notarization non-interactively afterward.

### 7. Testing / verification

1. Build unsigned locally (`swift build`), confirm app launches via
   `swift run` and transcodes a sample file correctly — functional check
   before adding packaging complexity.
2. Run the full `release.sh` pipeline once certs/credentials exist.
3. `spctl -a -vv TranscoderApp.app` and `spctl -a -vv TranscoderApp.dmg` should
   report `accepted` / `source=Notarized Developer ID` — this is the
   practical proxy for "opens cleanly on someone else's Mac with a plain
   double-click."
4. Sanity-check on a second machine if available (or a fresh macOS user
   account) since Gatekeeper's first-launch check is what actually matters.

## Open risk

Team ID needs to be confirmed once the Developer ID Application certificate
is created — not yet verified which Apple Developer Program account/Team ID
this will sign under (the current local keychain identity's parenthetical,
`FQ9LL5NN27`, is the visible clue but needs confirming against the actual
Developer ID cert once generated, since it's a different certificate type).

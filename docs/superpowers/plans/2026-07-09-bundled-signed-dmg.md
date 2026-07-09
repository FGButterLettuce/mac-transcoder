# Bundled, Signed, Notarized DMG — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Package mac-transcoder as a real `.app` bundle with ffmpeg/ffprobe embedded, code-signed with a Developer ID Application certificate, notarized by Apple, and shipped as a DMG that opens with a plain double-click on someone else's Mac.

**Architecture:** Split the Swift package into a testable `TranscoderCore` library (binary-locator logic) and the `TranscoderApp` executable (SwiftUI UI, unchanged behavior otherwise). Add a `Scripts/` pipeline (`build-app.sh` → `make-dmg.sh` → `sign-and-notarize.sh`) that assembles, signs, notarizes, and packages the app — no Xcode project, fully scriptable and re-runnable for future releases.

**Tech Stack:** Swift Package Manager, SwiftUI, XCTest, bash, `codesign`/`xcrun notarytool`/`xcrun stapler`/`hdiutil` (Apple command-line tools).

## Global Constraints

- Apple Silicon (arm64) only — no Intel/universal support (per spec).
- No App Sandbox entitlements (per spec — Developer ID distribution doesn't require it).
- ffmpeg/ffprobe binaries: osxexperts.net arm64 build (ffmpeg 8.1), verified dylib-free and functionally correct — see spec §1 for why (evermeet.cx has no arm64 build).
- Bundle identifier: `com.fgbutterlettuce.mac-transcoder`.
- Spec: `docs/superpowers/specs/2026-07-09-bundled-signed-dmg-design.md`

---

### Task 1: Restructure package into TranscoderCore + TranscoderApp targets

**Files:**
- Create: `Sources/TranscoderApp/TranscoderApp.swift` (moved from `Sources/TranscoderApp.swift`)
- Create: `Sources/TranscoderApp/ContentView.swift` (moved from `Sources/ContentView.swift`, unmodified in this task)
- Modify: `Package.swift`
- Delete: `Sources/TranscoderApp.swift`, `Sources/ContentView.swift` (old flat locations)
- Delete: `ContentView.swift`, `TranscoderApp.swift` (stale tracked duplicates at repo root — superseded by the `Sources/` restructuring done in an earlier, uncommitted session; dead code, not referenced by the package)

**Interfaces:**
- Produces: `Package.swift` defines targets `TranscoderCore` (library, `Sources/TranscoderCore`), `TranscoderApp` (executable, `Sources/TranscoderApp`, depends on `TranscoderCore`), `TranscoderCoreTests` (test target, `Tests/TranscoderCoreTests`, depends on `TranscoderCore`).

- [ ] **Step 1: Move the app source files into the new layout**

```bash
cd /Users/niranjanrakesh/Projects/Personal/mac-transcoder
mkdir -p Sources/TranscoderApp
git mv Sources/TranscoderApp.swift Sources/TranscoderApp/TranscoderApp.swift
git mv Sources/ContentView.swift Sources/TranscoderApp/ContentView.swift
git rm ContentView.swift TranscoderApp.swift
```

- [ ] **Step 2: Rewrite Package.swift**

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "mac-transcoder",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "TranscoderCore",
            path: "Sources/TranscoderCore"
        ),
        .executableTarget(
            name: "TranscoderApp",
            dependencies: ["TranscoderCore"],
            path: "Sources/TranscoderApp"
        ),
        .testTarget(
            name: "TranscoderCoreTests",
            dependencies: ["TranscoderCore"],
            path: "Tests/TranscoderCoreTests"
        ),
    ]
)
```

- [ ] **Step 3: Create an empty placeholder so the TranscoderCore target has something to compile (removed in Task 2)**

```bash
mkdir -p Sources/TranscoderCore
cat > Sources/TranscoderCore/.gitkeep-placeholder.swift <<'EOF'
// Placeholder — replaced by FFmpegLocator.swift in the next task.
EOF
```

- [ ] **Step 4: Verify the package still builds**

Run: `swift build 2>&1 | tail -20`
Expected: `Build complete!` with no errors (three targets compile: TranscoderCore, TranscoderApp, and the test target has nothing to run yet since there's no test file).

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "Restructure into TranscoderCore + TranscoderApp SPM targets, remove stale root duplicates"
```

---

### Task 2: FFmpegLocator with unit tests (TDD)

This is the actual bug fix: the in-progress `pickBin()` in `ContentView.swift` checks `Bundle.main.bundlePath + "/Contents/MacOS/" + name` (wrong directory — binaries will live in `Resources/`, not `MacOS/`) and silently falls back to a nonexistent path with no error when nothing is found (a regression — the previous version showed a friendly "ffmpeg not found" message). `FFmpegLocator` replaces `pickBin()` with correct, testable logic.

**Files:**
- Delete: `Sources/TranscoderCore/.gitkeep-placeholder.swift`
- Create: `Sources/TranscoderCore/FFmpegLocator.swift`
- Test: `Tests/TranscoderCoreTests/FFmpegLocatorTests.swift`

**Interfaces:**
- Produces: `public enum FFmpegLocator { public static func locate(binaryName: String, bundleResourcePath: String?, fallbackDirectories: [String] = ["/opt/homebrew/bin", "/usr/local/bin"], fileExists: (String) -> Bool = ...) -> String? }` — used by Task 3.

- [ ] **Step 1: Write the failing tests**

```swift
// Tests/TranscoderCoreTests/FFmpegLocatorTests.swift
import XCTest
@testable import TranscoderCore

final class FFmpegLocatorTests: XCTestCase {
    func test_prefersBundleResourcePath_whenItExists() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: "/App/Contents/Resources",
            fallbackDirectories: ["/opt/homebrew/bin"],
            fileExists: { $0 == "/App/Contents/Resources/ffmpeg" || $0 == "/opt/homebrew/bin/ffmpeg" }
        )
        XCTAssertEqual(found, "/App/Contents/Resources/ffmpeg")
    }

    func test_fallsBackToHomebrewPath_whenBundlePathMissing() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: "/App/Contents/Resources",
            fallbackDirectories: ["/opt/homebrew/bin", "/usr/local/bin"],
            fileExists: { $0 == "/opt/homebrew/bin/ffmpeg" }
        )
        XCTAssertEqual(found, "/opt/homebrew/bin/ffmpeg")
    }

    func test_returnsNil_whenNothingExists() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: "/App/Contents/Resources",
            fallbackDirectories: ["/opt/homebrew/bin", "/usr/local/bin"],
            fileExists: { _ in false }
        )
        XCTAssertNil(found)
    }

    func test_handlesNilBundleResourcePath() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: nil,
            fallbackDirectories: ["/opt/homebrew/bin"],
            fileExists: { $0 == "/opt/homebrew/bin/ffmpeg" }
        )
        XCTAssertEqual(found, "/opt/homebrew/bin/ffmpeg")
    }
}
```

- [ ] **Step 2: Remove the placeholder and run tests to verify they fail to compile (no FFmpegLocator yet)**

```bash
rm Sources/TranscoderCore/.gitkeep-placeholder.swift
```

Run: `swift test 2>&1 | tail -20`
Expected: FAIL — `error: cannot find 'FFmpegLocator' in scope`

- [ ] **Step 3: Implement FFmpegLocator**

```swift
// Sources/TranscoderCore/FFmpegLocator.swift
import Foundation

public enum FFmpegLocator {
    /// Finds a binary by name, preferring the app bundle's Resources
    /// directory (the shipped location once packaged as a real .app),
    /// falling back to Homebrew's install locations (for `swift run`
    /// during development, where there is no bundle). Returns nil if the
    /// binary isn't found anywhere, so callers can show a clear error
    /// instead of attempting to launch a nonexistent path.
    public static func locate(
        binaryName: String,
        bundleResourcePath: String?,
        fallbackDirectories: [String] = ["/opt/homebrew/bin", "/usr/local/bin"],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        var candidates: [String] = []
        if let bundleResourcePath {
            candidates.append(bundleResourcePath + "/" + binaryName)
        }
        candidates += fallbackDirectories.map { $0 + "/" + binaryName }
        return candidates.first(where: fileExists)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test 2>&1 | tail -20`
Expected: `Test Suite 'All tests' passed` — 4 tests, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "Add FFmpegLocator with unit tests, replacing the broken pickBin() logic"
```

---

### Task 3: Wire FFmpegLocator into ContentView, restore friendly missing-binary error

**Files:**
- Modify: `Sources/TranscoderApp/ContentView.swift`

**Interfaces:**
- Consumes: `FFmpegLocator.locate(binaryName:bundleResourcePath:fallbackDirectories:fileExists:) -> String?` from Task 2.

- [ ] **Step 1: Replace the file header (imports + pickBin) and add the missing-binary guard**

Replace the top of `Sources/TranscoderApp/ContentView.swift` (the `import SwiftUI` / `import UniformTypeIdentifiers` / `pickBin` block) with:

```swift
import SwiftUI
import UniformTypeIdentifiers
import TranscoderCore

private let ffmpegPath: String?  = FFmpegLocator.locate(binaryName: "ffmpeg", bundleResourcePath: Bundle.main.resourcePath)
private let ffprobePath: String? = FFmpegLocator.locate(binaryName: "ffprobe", bundleResourcePath: Bundle.main.resourcePath)
```

- [ ] **Step 2: Guard on missing binaries and update the ffprobe/ffmpeg call sites in `transcode(_:)`**

Replace the `transcode(_:)` function body with:

```swift
    @MainActor
    func transcode(_ src: URL) async {
        guard let ffmpegPath, let ffprobePath else {
            phase = .failed("ffmpeg not found\nThis build is missing its bundled ffmpeg — try reinstalling the app.")
            return
        }

        _ = src.startAccessingSecurityScopedResource()
        defer { src.stopAccessingSecurityScopedResource() }

        phase = .working("Detecting…")
        do {
            let streams  = try await ffprobe(src, ffprobePath: ffprobePath)
            let audio    = streams.first { $0.codec_type == "audio" }
            let channels = audio?.channels ?? 2
            let audioTag = channels > 2 ? "\(channels)ch → DPLII stereo" : "stereo"

            let (args, outName) = buildArgs(src: src, streams: streams)
            phase = .working("\(src.lastPathComponent)\n\(audioTag)")

            try await ffmpeg(args: args, ffmpegPath: ffmpegPath)
            phase = .done(outName)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
```

- [ ] **Step 3: Update the `ffprobe`/`ffmpeg` helper function signatures to take the resolved path as a parameter**

Replace:

```swift
private func ffprobe(_ url: URL) async throws -> [Stream] {
    let json = try await capture(ffprobePath, [
        "-v", "quiet", "-print_format", "json", "-show_streams", url.path
    ])
    struct W: Decodable { let streams: [Stream] }
    return try JSONDecoder().decode(W.self, from: Data(json.utf8)).streams
}
```

with:

```swift
private func ffprobe(_ url: URL, ffprobePath: String) async throws -> [Stream] {
    let json = try await capture(ffprobePath, [
        "-v", "quiet", "-print_format", "json", "-show_streams", url.path
    ])
    struct W: Decodable { let streams: [Stream] }
    return try JSONDecoder().decode(W.self, from: Data(json.utf8)).streams
}
```

Replace:

```swift
private func ffmpeg(args: [String]) async throws {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpegPath)
```

with:

```swift
private func ffmpeg(args: [String], ffmpegPath: String) async throws {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpegPath)
```

(the rest of `ffmpeg(args:ffmpegPath:)` and `capture` are unchanged)

- [ ] **Step 4: Build and manually verify against the Homebrew fallback path (no bundle yet, so `Bundle.main.resourcePath` will be nil in `swift run`)**

Run: `swift build 2>&1 | tail -10`
Expected: `Build complete!`

Run: `swift run TranscoderApp` (launches the app window), then drag a short test video onto it.
Expected: app transcodes successfully using `/opt/homebrew/bin/ffmpeg` (the fallback path) — confirms the guard + fallback logic works end to end before packaging is even involved. Quit the app (Cmd+Q) when confirmed.

- [ ] **Step 5: Run the unit tests once more to confirm nothing broke**

Run: `swift test 2>&1 | tail -10`
Expected: all 4 tests still pass (this task didn't touch `FFmpegLocator` itself).

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "Wire FFmpegLocator into ContentView, restore friendly missing-ffmpeg error"
```

---

### Task 4: Vendor ffmpeg/ffprobe binaries + third-party license notice

**Files:**
- Create: `Resources/ffmpeg` (binary, ~51MB)
- Create: `Resources/ffprobe` (binary, ~51MB)
- Create: `Resources/THIRD-PARTY-LICENSES.txt`

**Interfaces:**
- Produces: `Resources/ffmpeg`, `Resources/ffprobe`, `Resources/THIRD-PARTY-LICENSES.txt` — consumed by Task 5's `Scripts/build-app.sh`.

- [ ] **Step 1: Download and verify the binaries**

```bash
cd /Users/niranjanrakesh/Projects/Personal/mac-transcoder
mkdir -p Resources
curl -sL -o /tmp/ffmpeg-arm.zip https://www.osxexperts.net/ffmpeg81arm.zip
curl -sL -o /tmp/ffprobe-arm.zip https://www.osxexperts.net/ffprobe81arm.zip
unzip -o -j /tmp/ffmpeg-arm.zip -d Resources ffmpeg
unzip -o -j /tmp/ffprobe-arm.zip -d Resources ffprobe
chmod +x Resources/ffmpeg Resources/ffprobe
file Resources/ffmpeg Resources/ffprobe
```

Expected: both report `Mach-O 64-bit executable arm64`.

- [ ] **Step 2: Verify no third-party dylib dependencies**

Run: `otool -L Resources/ffmpeg | grep -v -E '/System/Library|/usr/lib'`
Expected: no output (every dependency is a system framework or `/usr/lib` dylib).

- [ ] **Step 3: Write the license notice**

```
// Resources/THIRD-PARTY-LICENSES.txt
This application bundles ffmpeg and ffprobe (version 8.1, arm64), built by
https://osxexperts.net with --enable-gpl (includes libx264, libx265, and
other GPL-licensed components), even though Transcoder itself only invokes
VideoToolbox (hardware H.264) and the native AAC encoder.

FFmpeg is licensed under the GNU General Public License version 2 or later:
https://www.gnu.org/licenses/gpl-2.0.html

FFmpeg source code: https://ffmpeg.org
  git clone git://git.ffmpeg.org/ffmpeg.git

Transcoder itself is not GPL-licensed; only the bundled ffmpeg/ffprobe
binaries are.
```

- [ ] **Step 4: Commit**

```bash
git add Resources/ffmpeg Resources/ffprobe Resources/THIRD-PARTY-LICENSES.txt
git commit -m "Vendor osxexperts.net arm64 ffmpeg/ffprobe 8.1, add GPL license notice"
```

Expected: git may print a warning about large files (~51MB each) — this is expected and fine (under GitHub's 100MB hard limit, per spec §1).

---

### Task 5: Info.plist + build-app.sh, verify unsigned app works with bundled binaries

**Files:**
- Create: `Packaging/Info.plist`
- Create: `Scripts/build-app.sh`

**Interfaces:**
- Produces: `.build/app-stage/Transcoder.app` (unsigned) — consumed by Task 6's `Scripts/make-dmg.sh`.

- [ ] **Step 1: Write Info.plist**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>TranscoderApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.fgbutterlettuce.mac-transcoder</string>
    <key>CFBundleName</key>
    <string>Transcoder</string>
    <key>CFBundleDisplayName</key>
    <string>Transcoder</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.video</string>
</dict>
</plist>
```

- [ ] **Step 2: Write the build script**

```bash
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
chmod +x "$APP_BUNDLE/Contents/Resources/ffmpeg" "$APP_BUNDLE/Contents/Resources/ffprobe"

echo "Built (unsigned): $APP_BUNDLE"
```

```bash
chmod +x Scripts/build-app.sh
```

- [ ] **Step 3: Run it and verify the bundle structure**

Run: `./Scripts/build-app.sh`
Expected: `Built (unsigned): .build/app-stage/Transcoder.app`

Run: `find .build/app-stage/Transcoder.app -type f`
Expected: `Contents/MacOS/TranscoderApp`, `Contents/Info.plist`, `Contents/Resources/ffmpeg`, `Contents/Resources/ffprobe`, `Contents/Resources/THIRD-PARTY-LICENSES.txt`

- [ ] **Step 4: Manually verify the packaged app finds its bundled ffmpeg (not the Homebrew fallback) and transcodes correctly**

Run: `open .build/app-stage/Transcoder.app`, then drag a short test video onto the window.
Expected: transcodes successfully. To confirm it's using the *bundled* binary rather than falling through to Homebrew, temporarily rename `/opt/homebrew/bin/ffmpeg` aside (`mv /opt/homebrew/bin/ffmpeg /opt/homebrew/bin/ffmpeg.bak`), relaunch the app, and confirm it still works — then restore (`mv /opt/homebrew/bin/ffmpeg.bak /opt/homebrew/bin/ffmpeg`). Quit the app when done.

- [ ] **Step 5: Commit**

```bash
git add Packaging/Info.plist Scripts/build-app.sh
git commit -m "Add Info.plist and build-app.sh, assembling an unsigned Transcoder.app"
```

(`.build/` is build output, not committed — confirm it's covered by `.gitignore`; if there's no `.gitignore` yet, add one with `.build/` in it as part of this commit.)

---

### Task 6: DMG assembly script, verify unsigned DMG works

**Files:**
- Create: `Scripts/make-dmg.sh`

**Interfaces:**
- Consumes: `.build/app-stage/Transcoder.app` from Task 5.
- Produces: `.build/Transcoder.dmg` — consumed by Task 7's `Scripts/sign-and-notarize.sh`.

- [ ] **Step 1: Write the DMG script**

```bash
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
```

```bash
chmod +x Scripts/make-dmg.sh
```

- [ ] **Step 2: Run it and verify the DMG mounts and the app launches from it**

Run: `./Scripts/make-dmg.sh`
Expected: `Built (unsigned) DMG: .build/Transcoder.dmg`

Run: `open .build/Transcoder.dmg`
Expected: Finder window opens showing `Transcoder.app` and an `Applications` symlink. Double-click `Transcoder.app` from the mounted volume (will show an "unidentified developer" Gatekeeper warning since it's unsigned — expected at this stage, resolved in Task 7). Right-click → Open to bypass, drag a test video, confirm it transcodes. Quit and eject the volume when done.

- [ ] **Step 3: Commit**

```bash
git add Scripts/make-dmg.sh
git commit -m "Add make-dmg.sh, packaging Transcoder.app into a drag-install DMG"
```

---

### Task 7: Signing + notarization script and one-time setup docs

**Files:**
- Create: `Scripts/sign-and-notarize.sh`
- Create: `Packaging/ONE-TIME-SETUP.md`

**Interfaces:**
- Consumes: `.build/app-stage/Transcoder.app` (Task 5), `.build/Transcoder.dmg` (Task 6), `Scripts/make-dmg.sh` (Task 6).
- Produces: signed + notarized + stapled `.build/app-stage/Transcoder.app` and `.build/Transcoder.dmg`.

- [ ] **Step 1: Write the one-time setup doc**

```markdown
// Packaging/ONE-TIME-SETUP.md
# One-time setup (per signing machine)

These steps use the existing Apple Developer Program membership and only
need to be done once (or once per machine that runs the release script).

## 1. Developer ID Application certificate

The local keychain currently only has an "Apple Development" identity
(for local device testing), not a "Developer ID Application" one (needed
to sign apps distributed outside the App Store).

1. Keychain Access → Certificate Assistant → Request a Certificate From a
   Certificate Authority... → save a CSR to disk (no CA email needed).
2. https://developer.apple.com/account/resources/certificates/add →
   choose "Developer ID Application" → upload the CSR → download the
   resulting `.cer` file.
3. Double-click the downloaded `.cer` to install it into the login
   keychain.
4. Verify: `security find-identity -v -p codesigning` should now list a
   `Developer ID Application: ...` identity alongside the existing
   `Apple Development` one.

## 2. Notarytool credentials

1. Generate an app-specific password at https://appleid.apple.com/
   (Sign-In and Security → App-Specific Passwords).
2. `xcrun notarytool store-credentials "notary-profile" \
     --apple-id "<your Apple ID email>" \
     --team-id "<Team ID, from the Developer ID Application cert or
     developer.apple.com/account>" \
     --password "<the app-specific password>"`
   This stores credentials in the login keychain under the profile name
   `notary-profile`, referenced by `Scripts/sign-and-notarize.sh`.

## Running the release pipeline once both are set up

```bash
export DEVELOPER_ID_IDENTITY="Developer ID Application: <Name> (<TEAMID>)"
export NOTARY_PROFILE="notary-profile"
./Scripts/build-app.sh
./Scripts/make-dmg.sh
./Scripts/sign-and-notarize.sh
```
```

- [ ] **Step 2: Write the signing/notarization script**

```bash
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
spctl -a -vv --type open "$DMG_PATH"

echo "Done: $DMG_PATH is signed, notarized, and stapled."
```

```bash
chmod +x Scripts/sign-and-notarize.sh
```

- [ ] **Step 3: Verify the script fails cleanly without credentials (expected — no cert/profile exists yet)**

Run: `unset DEVELOPER_ID_IDENTITY NOTARY_PROFILE; ./Scripts/sign-and-notarize.sh`
Expected: fails immediately with `DEVELOPER_ID_IDENTITY: Set DEVELOPER_ID_IDENTITY to...` (the `:?` guard), not a partial run — confirms the script doesn't silently proceed without real credentials.

- [ ] **Step 4: Commit**

```bash
git add Scripts/sign-and-notarize.sh Packaging/ONE-TIME-SETUP.md
git commit -m "Add sign-and-notarize.sh and one-time Developer ID / notarytool setup docs"
```

---

### Task 8: Attempt the one-time credential setup and run the full signed pipeline

This task is operational, not code — it's the "make it actually happen" step gated by Task 7's manual prerequisites. Attempt each part in order; stop and report clearly at the first genuinely-blocking manual gate rather than claiming completion.

- [ ] **Step 1: Check for a Developer ID Application identity**

Run: `security find-identity -v -p codesigning`
If a `Developer ID Application: ...` identity is already present, skip to Step 3.

- [ ] **Step 2: Attempt certificate creation**

Generate a CSR locally (`Certificate Assistant` via `security` CLI or Keychain Access), then use browser automation against developer.apple.com/account/resources/certificates/add (Chrome session may already be authenticated from prior Twogether Apple Developer Program work) to create and download a "Developer ID Application" certificate, then install it (`security import`). If this requires interactive Apple ID 2FA approval that can't be completed autonomously, stop here and report exactly what's needed from the user to finish this one step (per `Packaging/ONE-TIME-SETUP.md` §1).

- [ ] **Step 3: Attempt notarytool credential setup**

Check `xcrun notarytool history --keychain-profile notary-profile` to see if a profile already exists. If not, generating an app-specific password at appleid.apple.com typically requires interactive 2FA approval on a trusted device — this cannot be completed autonomously. If blocked here, stop and report exactly what's needed (per `Packaging/ONE-TIME-SETUP.md` §2), while confirming everything else (Tasks 1–7) is complete and ready to run the moment credentials exist.

- [ ] **Step 4: If both prerequisites are in place, run the full pipeline**

```bash
export DEVELOPER_ID_IDENTITY="Developer ID Application: <Name> (<TEAMID>)"
export NOTARY_PROFILE="notary-profile"
./Scripts/build-app.sh
./Scripts/make-dmg.sh
./Scripts/sign-and-notarize.sh
```

Expected final output: `Done: .build/Transcoder.dmg is signed, notarized, and stapled.` with both `spctl` checks reporting `accepted`.

- [ ] **Step 5: Final report**

Report which of Tasks 1–8 completed, the exact location of the resulting DMG (signed or unsigned, whichever was reached), and — if blocked at Step 2 or 3 — the precise remaining manual action needed from the user.

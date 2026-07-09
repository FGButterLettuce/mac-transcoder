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

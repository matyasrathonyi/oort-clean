# Building a release on a Mac

Written 2026-12-05. Today a release is built and signed on one Mac and stays there. Build 26 was notarised and
stapled by hand on 2026-12-05 (below). Nothing is uploaded, tagged or published. The open steps are at the end.

## Build it

```sh
scripts/release-local.sh                      # into build/release-local/
scripts/release-local.sh --out <folder>
```

It needs a tree with no changes (it builds the commit `git rev-parse HEAD` names), Xcode and `xcodegen`, and a valid
"Developer ID Application" identity in the login keychain. It finds the identity with
`security find-identity -v -p codesigning` and uses it by name; the key is never read, printed or exported. Another
identity name: `--identity "<name>"` or `OORTCLEAN_SIGN_IDENTITY`.

The script:

1. Runs `scripts/check-release.sh`: `xcodegen` and `xcodebuild` (target `OortClean`, Release) through the shared lock,
   then checks the binary holds no Dev code.
2. Copies `oort clean.app` to the output folder and sets its build number (`CFBundleVersion`) to the commit count
   (`git rev-list --count HEAD`). The version (`CFBundleShortVersionString`) is the one in `project.yml`.
3. Signs the nested resource bundles, then the app, with the hardened runtime and a secure timestamp
   (`codesign --options runtime --timestamp`). The timestamp is Apple's timestamp service; nothing else is sent.
4. Builds `oort-clean-<version>-<build>.dmg` with `hdiutil`: the app and a link to `/Applications`, no background.
   Signs the DMG.
5. Writes `SHA256SUMS.txt` (the DMG), `verify.txt` and `BUILD.txt` (commit, date, identity name, sizes, the
   verification output).

A `codesign` call that takes longer than 120 s is stopped: it is waiting on a keychain prompt, which nobody may be
there to answer.

## What is signed, and with what

- The app `com.oortdrive.clean` and its two resource bundles, and the DMG, with the Developer ID Application
  identity.
- Hardened runtime on. No entitlements: the app is not sandboxed (it reads the disk and moves what the rules name)
  and uses nothing the hardened runtime withholds: no JIT, no unsigned libraries, no Apple events, no camera,
  microphone or location. `codesign -d --entitlements -` prints none.
- The Xcode project itself still signs ad hoc (`project.yml`); only this script signs with Developer ID.

## Check it

```sh
codesign --verify --deep --strict --verbose=2 "build/release-local/oort clean.app"
codesign -d --entitlements - "build/release-local/oort clean.app"
spctl -a -vv "build/release-local/oort clean.app"
```

`spctl` rejects the app with `source=Unnotarized Developer ID` until it is notarised. `verify.txt` holds the output
of a build.

What a person meets with a build that is not notarised, observed in a test guest on macOS 27.2 on 2026-12-05 (the DMG
marked as downloaded by Safari, the app copied to `/Applications`):

1. Opening the app: "“oort clean” Not Opened. Apple could not verify “oort clean” is free of malware that may harm
   your Mac or compromise your privacy." Buttons: "Move to Trash" and "Done".
2. System Settings, Privacy & Security, under Security: "“oort clean” was blocked to protect your Mac." with
   "Open Anyway".
3. "Open “oort clean”? Apple is not able to verify that it is free from malware that could harm your Mac or
   compromise your privacy. Don’t open this unless you are certain it is from a trustworthy source." Buttons: "Move
   to Trash", "Open Anyway", "Done".
4. "You are attempting to open an app that may cause harm to your Mac or compromise your privacy. Enter an
   administrator’s name and password to continue with Privacy & Security."

So without notarising, a person needs an administrator's password to open it. A notarised build should show only
macOS's usual question for an app downloaded from the internet (not observed yet).

Never open the release build on a development Mac; a VM guest is the place to see it start
(`AGENTS.md`).

## Not done yet: open steps for the owner

- Put notarising into `scripts/release-local.sh`. It was done by hand for build 26 on 2026-12-05:
  `xcrun notarytool submit <dmg> --key <key file> --key-id <id> --issuer <id> --wait` with an App Store Connect API
  key kept outside this repository, then `xcrun stapler staple <dmg>`. Apple accepted it; `spctl` then answered
  `accepted, source=Notarized Developer ID` for the DMG and for the app inside it. Stapling changes the DMG, so its
  checksum is taken after stapling. Not observed yet: opening the notarised DMG on a Mac that has never seen it.
- Publish: where the DMG is hosted, the download page and its checksum, a git tag for the version.
- An update mechanism for oort clean itself. It has none today; how a person learns of a new version is open.
- A Homebrew cask.
- Intel Macs: the Release build is arm64 only today (`codesign -dvv` says `Mach-O thin (arm64)`). A universal build
  would need `ARCHS` set and a check on an Intel Mac.
- A DMG with a background picture and window layout.

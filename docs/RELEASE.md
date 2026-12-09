# Building a release on a Mac

Written 2026-12-05, notarising added to the script 2026-12-09. Today a release is built, signed, notarised and
stapled on one Mac and stays there. Nothing is uploaded, tagged or published. How it would be published is in
"Publishing: the plan"; the open steps are at the end.

## Build it

```sh
scripts/release-local.sh                      # into build/release-local/, signed, not notarised
scripts/release-local.sh --out <folder>
scripts/release-local.sh --notary-key <AuthKey_ID.p8> --notary-issuer <issuer id>   # notarised and stapled
scripts/release-local.sh --notary-profile <profile>                               # the same, from a stored profile
```

It needs a tree with no changes (it builds the commit `git rev-parse HEAD` names), Xcode and `xcodegen`, and a valid
"Developer ID Application" identity in the login keychain. It finds the identity with
`security find-identity -v -p codesigning` and uses it by name; the key is never read, printed or exported. Another
identity name: `--identity "<name>"` or `OORTCLEAN_SIGN_IDENTITY`.

Notarising needs an App Store Connect API key (a `.p8` file with its key id and issuer id), kept outside this
repository on the Mac that builds. The script takes its path with `--notary-key` or `OORTCLEAN_NOTARY_KEY`, the
issuer with `--notary-issuer` or `OORTCLEAN_NOTARY_ISSUER`, and the key id from `--notary-key-id`,
`OORTCLEAN_NOTARY_KEY_ID` or the file name `AuthKey_<id>.p8`. A profile stored once with
`xcrun notarytool store-credentials` works too: `--notary-profile` or `OORTCLEAN_NOTARY_PROFILE`. The script never
reads the key itself, prints it, or writes its path or ids into the output; it prints only whether a key was given.
With no key, or with `--no-notarize`, it builds a signed DMG that is not notarised and `BUILD.txt` says so.

The script:

1. Runs `scripts/check-release.sh`: `xcodegen` and `xcodebuild` (target `OortClean`, Release) through the shared lock,
   then checks the binary holds no Dev code.
2. Copies `oort clean.app` to the output folder and sets its build number (`CFBundleVersion`) to the commit count
   (`git rev-list --count HEAD`). The version (`CFBundleShortVersionString`) is the one in `project.yml`.
3. Trims Sparkle again (`scripts/trim-sparkle.sh`), then signs the nested code (the resource bundles and
   Sparkle's parts), then the app, with the hardened runtime and a secure timestamp
   (`codesign --options runtime --timestamp`). The timestamp is Apple's timestamp service; nothing else is sent.
4. Builds `oort-clean-<version>-<build>.dmg` with `hdiutil`: the app and a link to `/Applications`, no background,
   compressed with LZMA (`-format ULMO`, read by macOS 10.15 and later; zlib level 9 until 2026-12-09). Signs the
   DMG.
5. With a key: sends the DMG to Apple's notary service (`xcrun notarytool submit --wait`, at most an hour), keeps
   Apple's answer in `notary-submit.json` and its log in `notary-log.json`, and stops unless the answer is
   `Accepted`. Then staples the ticket to the DMG and to the app copy (`xcrun stapler staple`, three tries 20 s
   apart, since the ticket can take a moment to reach Apple's ticket service).
6. Writes `SHA256SUMS.txt` (the DMG, taken after stapling, which changes the DMG) and `verify.txt`. A notarised
   build stops with an error unless `spctl` accepts both the app and the DMG as `source=Notarized Developer ID`.
7. Runs `scripts/budgets.sh --app --dmg` on the signed app and the DMG, and stops with an error on any miss: an
   untrimmed Sparkle, another version or framework, an updater setting changed, an unnamed executable, a download
   over its limit.
8. For a notarised build, writes the update feed `appcast.xml` for this DMG, signed with the EdDSA key in the login
   keychain ("Updates", below).
9. Last, writes `BUILD.txt` (commit, date, identity name, whether it is notarised and the submission id, sizes, the
   verification output). Only a build that passed every step above has one.

The output folder holds only one build. At the start the script removes the files it writes (`appcast.xml`,
`BUILD.txt`, `FAILED.txt`, the checksums, the notary answers, earlier DMGs). When any step fails, or the script is
stopped, it removes `appcast.xml`, `BUILD.txt` and `SHA256SUMS.txt`, renames the DMG to `...dmg.FAILED` and writes
`FAILED.txt`, which says that nothing in the folder is a release. Publish only from a folder with `BUILD.txt` and no
`FAILED.txt`.

The script never traces itself (`set +x` at its start), so `bash -x` cannot write the notary key id or issuer id
into a log.

A `codesign` call that takes longer than 120 s is stopped: it is waiting on a keychain prompt, which nobody may be
there to answer.

## What is signed, and with what

- The app `com.oortdrive.clean`, its two resource bundles, Sparkle's framework with its `Autoupdate` and
  `Updater.app` ("Updates", below), and the DMG, with the Developer ID Application identity.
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

`spctl` rejects the app with `source=Unnotarized Developer ID` until it is notarised; a notarised build answers
`accepted, source=Notarized Developer ID`, and `xcrun stapler validate` confirms the ticket on the DMG and the app.
`verify.txt` holds the output of a build.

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

So without notarising, a person needs an administrator's password to open it.

What a person meets with a notarised build, observed on 2026-12-09 in a clean test guest on macOS 27.2 with
"Allow applications from" at its default, "App Store & Known Developers": build 102 made by
`scripts/release-local.sh` with a notary key, the DMG marked as downloaded by Safari.

1. Opening the DMG: no question. Finder shows the window with "Applications" and "oort clean".
2. Dragging the app onto Applications: Finder copies it and keeps the download mark.
3. Opening the app: macOS's usual question, once: "“oort clean” is an app downloaded from the Internet. Are you
   sure you want to open it?" with "Safari downloaded this file today at 1:29 PM. Apple checked it for malicious
   software and none was detected." Buttons: "Cancel" and "Open".
4. After "Open": the app's first-launch choice ("Let oort clean see your disk"). No administrator's password.

With "Allow applications from" set to "App Store" only, macOS refuses the DMG itself ("can't be opened because it
was not downloaded from the App Store") and offers "Open Anyway" in Privacy & Security, as for any app from outside
the App Store.

Never open the release build on a development Mac; a VM guest is the place to see it start
(`AGENTS.md`).

## Publishing: the plan

Written 2026-12-09. Nothing here has been done; each step that publishes waits for the owner's yes.

1. The version. The owner decided on 2026-12-09 that the first public release is 1.0. `project.yml` sets
   `CFBundleShortVersionString` to 1.0.0, three parts like the earlier test builds, so the tag is `v1.0.0`. Sparkle
   compares the build number (`CFBundleVersion`), not this string, and its comparator also orders 1.0.1 and 1.1 after
   1.0.0. The build number is the commit count on `main`, so it only grows as long as releases are built from `main`
   and its history is never rewritten. An updater compares build numbers, so this matters once there is one.
2. Build on the Mac that has the Developer ID identity, from a clean checkout of the commit to release:
   `scripts/release-local.sh --notary-key <file> --notary-issuer <id>`. Keep `BUILD.txt`, `SHA256SUMS.txt`,
   `verify.txt` and the notary log with the release notes, outside the repository.
3. Open the notarised DMG in a clean guest, as below ("What a person meets"), before anyone else sees it.
4. Tag the commit `BUILD.txt` names: `git tag -a v<version> <commit> -m "oort clean <version> (<build>)"`, and push the
   tag.
5. A GitHub Release of the public repository for that tag, with the DMG and `SHA256SUMS.txt` as its assets:
   `gh release create v<version> <dmg> SHA256SUMS.txt --title "oort clean <version>" --notes-file <notes>`. The
   DMG's address is then `https://github.com/matyasrathonyi/oort-clean/releases/download/v<version>/<dmg name>`.
6. The download page on oortclean.com (built from `site/` by another builder) links that address and shows the
   version, the size, "Apple silicon, macOS 14 or later" and the SHA-256 from `SHA256SUMS.txt`.
7. The update feed: copy `appcast.xml` from the build's output folder to `site/appcast.xml`, served as
   `https://oortclean.com/appcast.xml` (the address in every copy's Info.plist, so it never moves). It is served
   from the owner's domain, never from GitHub, so the address built into the app stays the owner's whoever hosts the
   DMG. The feed names the GitHub address of the DMG, so the DMG host can change later without changing the app. The
   host must not cache it for long, or a new version reaches people late. Publish the feed last, after the DMG's
   address answers: a feed that names a missing DMG makes every copy fail its update.

Why GitHub Releases for the DMG: the repository is public and GPL-3.0, so the binary sits next to the source and the
tag it was built from; it costs nothing, needs no new account, and the asset address is permanent. What it does not
give: download counts beyond GitHub's own per-asset count, and the address is github.com, not the owner's domain.
The alternative is a file bucket behind oortclean.com on Cloudflare (R2): the owner's domain in the link, but a new
service to set up and keep paying for. Neither changes the app as long as the feed lives on oortclean.com, so
GitHub Releases first is the cheaper start.

## Updates

Built 2026-12-09, after the owner chose "Sparkle, trimmed" with automatic checks "On by default". What the person
sees and what leaves the Mac: `docs/SPEC.md` section 7, "Updates".

- Sparkle 2.10.1, pinned in `project.yml` by commit (`ab7d71291238df6e0492143b120c9b696a35f603`, where the tag
  2.10.1 pointed on 2026-12-09, read from GitHub), so a moved tag changes nothing. That commit's `Package.swift` names
  Sparkle's binary with its SHA-256, which Swift Package Manager checks on download. The `embed` line of
  `scripts/budgets.tsv` names the same version and commit; a test fails when they differ. The Xcode build of the released target trims it (`scripts/trim-sparkle.sh`: no XPC services, no headers,
  Base and en only, arm64 only) and `scripts/release-local.sh` runs the trim again before it signs;
  `scripts/budgets.sh` fails an app that is not trimmed, carries another framework, or has an updater setting other
  than the `require-plist` lines. The Dev build links no Sparkle.
- What it cost, measured 2026-12-09 on main at a37ff2b, unsigned, DMG with zlib level 9: the download 3,461,197
  bytes without it, 3,808,669 with it trimmed (4,322,523 untrimmed); the app on disk 6,976 KB without it, 7,992 KB
  trimmed. Signed, notarised and stapled, the zlib DMG with Sparkle was 3,872,795 bytes, over even the 3,850,000 the
  owner had agreed to for it, so the DMG moved to LZMA: 2,836,523 bytes for the same app, unsigned, and the download
  limit stays 3,500,000.
- Signing: Sparkle's `Autoupdate`, its `Updater.app` and the framework are signed with the Developer ID identity,
  inside out, like the app's own parts.
- The EdDSA key: made with Sparkle's `generate_keys --account oort-clean` on the Mac that holds the Developer ID
  identity. The private key is kept only in that Mac's login keychain, as a password item of the service
  `https://sparkle-project.org`, account `oort-clean`; it is never printed. The item trusts only `generate_keys`,
  which made it; any other tool that reads it raises a keychain question, and on a Mac nobody watches that question
  is a refusal. So for each feed `scripts/release-local.sh` has `generate_keys` export the key into a new private
  folder (umask 077), signs and checks the feed with it, and removes the folder at once, also when a step fails. The
  key is on disk for those seconds only. (`generate_keys` refuses to write to a path that exists, so a pipe cannot
  carry it.) The folder and the copy of the DMG made for the feed are removed on any exit, also on Ctrl-C, a kill
  or a hang-up. A `kill -9`, a crash of the shell or a power loss in those seconds cannot be caught: the key file
  (`key`, mode 600, readable only by the account that ran the script) stays in a folder named
  `oortclean-key.XXXXXX` in `$TMPDIR`, which macOS empties only at its own pace. After such a stop, remove it:
  `rm -rf "$TMPDIR"/oortclean-key.* "$TMPDIR"/oortclean-appcast.*`. The public key is `SUPublicEDKey` in
  `project.yml`. Back the private key up once, by hand, into the owner's password manager:
  `generate_keys --account oort-clean -x <file>` writes it to a file, which goes into the password manager and is then
  deleted. Without it, no copy in the world accepts another update signed with a new key until the app is shipped
  again with Sparkle's key rotation.
- The feed: `scripts/release-local.sh` writes `appcast.xml` for a notarised build, with Sparkle's `generate_appcast`
  and the key in the keychain. It checks that the keychain's key is the app's `SUPublicEDKey`, that the one item is
  signed and its signature verifies against the DMG, that the feed itself is signed, and that it names the DMG at the
  GitHub Release of the tag `v<version>` (another address: `--appcast-url-prefix`). It uploads nothing.
- Fixed by the app: the feed address is a constant the updater's delegate returns (`App/Updater.swift`), any feed
  address in the app's preferences is removed at start, and the system profile is switched off at start. In Sparkle
  2.10.1 a `SUFeedURL` in the preferences would otherwise win over Info.plist.
- A test feed for a guest: `scripts/release-local.sh --test-feed <url>` builds the same app compiled with
  `OORTCLEAN_TEST_FEED`, writes `<url>` into its Info.plist as `OortCleanTestFeed` before signing, and names its DMG
  `...-test-feed.dmg`. Only such a build reads that key. It writes no feed and skips the budgets, which refuse it
  (`forbid-plist-key` and `forbid-string OortCleanTestFeed`), as `scripts/check-release.sh` refuses its code in a
  normal build.
- Build numbers: Sparkle offers an update when the feed's `CFBundleVersion` is higher than the running copy's. The
  build number is the commit count on `main` (step 1 above), so a release built from another branch or after a
  rewritten history could go backwards.
- Seen 2026-12-09 in a clean macOS 27.2 guest, twice, with two notarised and stapled LZMA builds made by
  `scripts/release-local.sh` each time. The second time, after the review fixes: 0.1.0 (build 111, a `--test-feed`
  build asking a local test server, 2,850,372 bytes) and 0.1.1 (build 112, a normal build with its signed feed,
  2,850,382 bytes). The 0.1.0 DMG, marked as downloaded by Safari, opened with no question; the app, dragged to
  Applications, showed the usual "downloaded from the Internet" dialog once. Before its first launch the guest's
  preferences were given a foreign `SUFeedURL` and `SUEnableSystemProfiling` on: the app removed the address, wrote
  Sparkle's profile setting off, and asked only its own feed, with no query string (`User-Agent: oort clean/0.1.0
  Sparkle/2.10.1`, plus `Accept`, `Accept-Language` and `Accept-Encoding`). Sparkle offered 0.1.1 at launch. With
  Settings open on About, "Check now" asked again and "Last checked" moved from 5:38 to 5:40 PM without leaving
  Settings. "Install Update" downloaded the DMG, "Install and Relaunch" replaced the copy in Applications with no
  password, and the app came back as 0.1.1 (build 112), which `spctl` accepts as "Notarized Developer ID". With "Show
  in the menu bar" on, the old menu bar part was gone and a new one ran from the new bundle (`docs/MENU-BAR.md`,
  "After an update"). The first time (builds 106 and 107, before the review fixes) gave the same result, with the
  feed pointed at the test server through the preferences, which the app no longer allows. Sparkle's window uses its
  own English strings, which have an em dash and an exclamation mark.

## Not done yet: open steps for the owner

Checked 2026-12-09 for whether each blocks a first public release.

- Back up the EdDSA private key ("Updates", above). Blocking: without a backup, losing that one Mac's keychain stops
  every future update.
- A Homebrew cask. Not blocking: it needs a published DMG at a fixed address with its SHA-256, so it comes after
  the first release. Homebrew's own cask repository asks that an app be notable; an own tap works at once.
- Intel Macs. Not blocking, as long as the download page says Apple silicon. The Release build is arm64 only today
  (`codesign -dvv` says `Mach-O thin (arm64)`); `LSMinimumSystemVersion` is 14.0, so Intel Macs that run macOS 14 or
  later cannot run it. A universal build needs `ARCHS` set, a check on an Intel Mac, and room in the download
  budget: the binary roughly doubles; the DMG's limit is 3,500,000 bytes.
- A DMG with a background picture and window layout. Not blocking: the DMG today shows the app and a link to
  Applications, which is what a person needs. It would cost bytes in the download budget.

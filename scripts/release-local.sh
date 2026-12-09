#!/bin/bash
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Builds a Developer ID signed oort clean and a signed DMG on this Mac, and notarises and staples the DMG when it is
# given an App Store Connect API key. It does not upload, tag or publish anything. See docs/RELEASE.md.
#
#   scripts/release-local.sh [--out <folder>] [--identity "<Developer ID Application: ...>"]
#                            [--notary-key <AuthKey_ID.p8> --notary-issuer <issuer id> [--notary-key-id <id>]]
#                            [--notary-profile <notarytool keychain profile>] [--no-notarize]
#                            [--appcast-url-prefix <url>] [--sparkle-account <keychain account>]
#                            [--test-feed <url>]
#
# Steps: refuse a tree with changes; build the released target through scripts/check-release.sh (which proves the
# binary holds no Dev code); copy the app; set its build number from the commit count; sign it with the hardened
# runtime, a secure timestamp and no entitlements; build a plain DMG (the app and a link to /Applications); sign
# the DMG; notarise the DMG with Apple and staple the ticket to the DMG and to the app copy; write SHA-256 checksums
# (after stapling, which changes the DMG); verify; check the budgets; for a notarised build, write the update feed
# appcast.xml for this DMG, signed with the EdDSA key in the keychain; and last, BUILD.txt. The signing keys are used
# through the keychain and the API key by its path; none is read by this script, printed or exported, and no path is
# written anywhere.
#
# The output folder holds only this build: the files this script writes are removed from it at the start. When any
# step fails, the script removes appcast.xml, BUILD.txt and SHA256SUMS.txt, renames the DMG to ...dmg.FAILED and
# writes FAILED.txt, so nothing in the folder looks like a build to publish.
#
# The API key: --notary-key or OORTCLEAN_NOTARY_KEY (the .p8 file, kept outside the repository), its key id from
# --notary-key-id, OORTCLEAN_NOTARY_KEY_ID or the file name AuthKey_<id>.p8, and --notary-issuer or
# OORTCLEAN_NOTARY_ISSUER. Or a profile stored once with `xcrun notarytool store-credentials`: --notary-profile or
# OORTCLEAN_NOTARY_PROFILE. With neither, or with --no-notarize, the DMG is signed but not notarised, and BUILD.txt
# says so.
#
# The feed (docs/RELEASE.md, "Updates"): Sparkle's generate_appcast, with the EdDSA key kept in the login keychain
# under the account --sparkle-account or OORTCLEAN_SPARKLE_ACCOUNT (default oort-clean). The DMG's address in it is
# --appcast-url-prefix or OORTCLEAN_APPCAST_URL_PREFIX followed by the DMG's name; the default is the GitHub Release of
# the tag v<version>. Nothing is uploaded: appcast.xml goes to the output folder, to be put in site/ when publishing.
#
# scripts/budgets.sh checks the signed app and the DMG before the feed and BUILD.txt are written, and a miss fails the
# build: a build whose Sparkle is not trimmed, not the pinned version or not set as budgets.tsv requires never comes
# out as a finished build.
#
# --test-feed <url>: a test build for a guest (docs/RELEASE.md, "Updates"), never released. It is compiled with
# OORTCLEAN_TEST_FEED, so its updater asks the feed at <url>, written into its Info.plist as OortCleanTestFeed before
# signing. Its DMG is named ...-test-feed.dmg, BUILD.txt says it is a test build, no appcast.xml is written, and the
# budgets are not run, because they refuse it by design (forbid-plist-key and forbid-string OortCleanTestFeed).

set -euo pipefail
# Never traced: the notary key id and issuer id are arguments of the commands below, and `bash -x` would print them
# into whatever log keeps this script's output.
{ set +x; } 2>/dev/null
cd "$(dirname "$0")/.."
repo="$(pwd)"

out="$repo/build/release-local"
identity="${OORTCLEAN_SIGN_IDENTITY:-Developer ID Application}"
notary_key="${OORTCLEAN_NOTARY_KEY:-}"
notary_key_id="${OORTCLEAN_NOTARY_KEY_ID:-}"
notary_issuer="${OORTCLEAN_NOTARY_ISSUER:-}"
notary_profile="${OORTCLEAN_NOTARY_PROFILE:-}"
notarize=auto
appcast_prefix="${OORTCLEAN_APPCAST_URL_PREFIX:-}"
sparkle_account="${OORTCLEAN_SPARKLE_ACCOUNT:-oort-clean}"
test_feed=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="${2:?--out needs a folder}"; shift ;;
    --identity) identity="${2:?--identity needs a name}"; shift ;;
    --notary-key) notary_key="${2:?--notary-key needs a file}"; shift ;;
    --notary-key-id) notary_key_id="${2:?--notary-key-id needs an id}"; shift ;;
    --notary-issuer) notary_issuer="${2:?--notary-issuer needs an id}"; shift ;;
    --notary-profile) notary_profile="${2:?--notary-profile needs a name}"; shift ;;
    --no-notarize) notarize=no ;;
    --appcast-url-prefix) appcast_prefix="${2:?--appcast-url-prefix needs a URL}"; shift ;;
    --sparkle-account) sparkle_account="${2:?--sparkle-account needs a name}"; shift ;;
    --test-feed) test_feed="${2:?--test-feed needs a URL}"; shift ;;
    -h|--help) sed -n '5,45p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# A clean tree at a stated commit: nothing changed or untracked that Git would see.
if [ -n "$(git status --porcelain)" ]; then
  echo "The tree has changes. Commit or remove them first:" >&2
  git status --short >&2
  exit 1
fi
commit="$(git rev-parse HEAD)"
build_number="$(git rev-list --count HEAD)"
echo "Building $commit (build $build_number)"

# The identity must be in the keychain and valid. Only its name is shown.
match="$(security find-identity -v -p codesigning | grep -F "\"$identity" | head -1 | sed -E 's/.*"(.*)"/\1/' || true)"
[ -n "$match" ] || { echo "No valid signing identity named \"$identity\"" >&2; exit 1; }
identity="$match"
echo "Identity: $identity"

# The notary credentials, checked before the long build. Only whether they are there is shown, never a path or an id.
notary_auth=()
if [ "$notarize" != no ]; then
  if [ -n "$notary_profile" ]; then
    notary_auth=(--keychain-profile "$notary_profile")
  elif [ -n "$notary_key" ]; then
    [ -r "$notary_key" ] || { echo "The notary key file given cannot be read" >&2; exit 1; }
    if [ -z "$notary_key_id" ]; then
      notary_key_id="$(basename "$notary_key" | sed -n -E 's/^AuthKey_([A-Z0-9]+)\.p8$/\1/p')"
      [ -n "$notary_key_id" ] || { echo "No key id: name the file AuthKey_<id>.p8 or pass --notary-key-id" >&2; exit 1; }
    fi
    [ -n "$notary_issuer" ] || { echo "The notary key needs its issuer id (--notary-issuer or OORTCLEAN_NOTARY_ISSUER)" >&2; exit 1; }
    notary_auth=(--key "$notary_key" --key-id "$notary_key_id" --issuer "$notary_issuer")
  fi
  if [ "${#notary_auth[@]}" -gt 0 ]; then notarize=yes; else notarize=no; fi
fi
if [ "$notarize" = yes ]; then echo "Notarising: yes, with the key given"; else echo "Notarising: no (no notary key given, or --no-notarize)"; fi

# Temporary folders are removed on any exit, also on Ctrl-C, a kill or a hang-up. A kill -9 or a power loss cannot
# be caught: docs/RELEASE.md, "Updates", says what may be left and how to remove it.
# Until the last line, a stop of any kind marks the output folder FAILED (see the header).
tmp_paths=()
out_ready=""
finished=no
cleanup() {
  if [ "${#tmp_paths[@]}" -gt 0 ]; then rm -rf "${tmp_paths[@]}"; fi
  if [ "$finished" != yes ] && [ -n "$out_ready" ]; then
    rm -f "$out/appcast.xml" "$out/BUILD.txt" "$out/SHA256SUMS.txt"
    if [ -n "${dmg:-}" ] && [ -f "$dmg" ]; then mv -f "$dmg" "$dmg.FAILED"; fi
    printf '%s\n' "FAILED: this build of commit $commit did not finish. Nothing in this folder is a release." \
      "Do not publish, tag or upload anything from it. The reason is in the script's output." > "$out/FAILED.txt"
    echo "FAILED: nothing in $out is a release (FAILED.txt)." >&2
  fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if [ -n "$test_feed" ]; then
  echo "Test feed build: asks $test_feed. Never to be released."
  OORTCLEAN_TEST_FEED=1 scripts/check-release.sh
else
  scripts/check-release.sh
fi

built="build/DD/Build/Products/Release/oort clean.app"
[ -d "$built" ] || { echo "No release app at $built" >&2; exit 1; }

mkdir -p "$out"
app="$out/oort clean.app"
# Only this build's files: nothing a reused folder kept from an earlier build, failed or not.
rm -rf "$app"
rm -f "$out/appcast.xml" "$out/BUILD.txt" "$out/FAILED.txt" "$out/SHA256SUMS.txt" "$out/verify.txt" \
  "$out/notary-submit.json" "$out/notary-log.json" "$out"/oort-clean-*.dmg "$out"/oort-clean-*.dmg.FAILED
out_ready=1
ditto "$built" "$app"

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$app/Contents/Info.plist"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
[ "$bundle_id" = "com.oortdrive.clean" ] || { echo "Unexpected bundle id: $bundle_id" >&2; exit 1; }

# Sparkle as the app uses it (the Xcode build trims it already; a second run changes nothing). Signed below.
scripts/trim-sparkle.sh "$app"
if [ -n "$test_feed" ]; then
  /usr/libexec/PlistBuddy -c "Add :OortCleanTestFeed string $test_feed" "$app/Contents/Info.plist"
fi

# Sign inside out: nested code first, then the app. No entitlements: the app is not sandboxed (README) and uses no
# capability the hardened runtime withholds (no JIT, no unsigned libraries, no Apple events, no camera or microphone).
# Sparkle's Autoupdate is a bare executable inside its framework, signed before the framework like its Updater.app.
# A codesign that waits longer than 120 s is taken as a keychain prompt and stopped.
sign() {
  timeout 120 codesign --force --options runtime --timestamp --sign "$identity" "$@"
}
while IFS= read -r -d '' nested; do
  sign "$nested"
done < <(find "$app/Contents" -depth ! -type l \( -name "*.framework" -o -name "*.dylib" -o -name "*.bundle" -o -name "*.xpc" -o -name "*.app" -o \( -name Autoupdate -type f \) \) -print0)
sign "$app"

# The DMG: the app and a link to /Applications, nothing else.
dmg="$out/oort-clean-$version-$build_number${test_feed:+-test-feed}.dmg"
stage="$(mktemp -d "${TMPDIR:-/tmp}/oortclean-dmg.XXXXXX")"
tmp_paths+=("$stage")
ditto "$app" "$stage/oort clean.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
# LZMA (ULMO): read by macOS 10.15 and later, and the app needs 14. About 970,000 bytes smaller than zlib level 9
# (UDZO) for the same app with Sparkle (measured 2026-12-09: 2,836,523 against 3,809,847 bytes, unsigned).
hdiutil create -quiet -volname "oort clean" -srcfolder "$stage" -fs HFS+ -format ULMO "$dmg"
timeout 120 codesign --force --timestamp --sign "$identity" "$dmg"

# Notarising: the DMG goes to Apple's notary service, which checks the DMG and the app in it and issues a ticket. The
# ticket is stapled to the DMG and to the app copy, so Gatekeeper accepts them without asking Apple over the network.
notary_id=""
notary_status="not notarised"
if [ "$notarize" = yes ]; then
  submit="$out/notary-submit.json"
  xcrun notarytool submit "$dmg" "${notary_auth[@]}" --wait --timeout 1h --output-format json > "$submit" || true
  read_json() { /usr/bin/python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "$1" "$2" 2>/dev/null || true; }
  notary_id="$(read_json "$submit" id)"
  notary_status="$(read_json "$submit" status)"
  echo "Notary submission ${notary_id:-(none)}: ${notary_status:-no answer}"
  if [ -n "$notary_id" ]; then
    xcrun notarytool log "$notary_id" "${notary_auth[@]}" "$out/notary-log.json" >/dev/null 2>&1 || true
  fi
  if [ "$notary_status" != "Accepted" ]; then
    echo "Apple did not accept the DMG. Its log: $out/notary-log.json" >&2
    exit 1
  fi
  # The ticket can take a moment to reach Apple's ticket service after the answer: three tries.
  staple() {
    local i
    for i in 1 2 3; do
      xcrun stapler staple "$1" && return 0
      [ "$i" = 3 ] || sleep 20
    done
    return 1
  }
  staple "$dmg" || { echo "Stapling the DMG failed" >&2; exit 1; }
  staple "$app" || { echo "Stapling the app failed" >&2; exit 1; }
  notary_status="notarised and stapled"
fi

# Checksums, after stapling, from inside the folder so the file names are bare.
(cd "$out" && shasum -a 256 "$(basename "$dmg")" > SHA256SUMS.txt)

# Verification. Without notarising, spctl is expected to refuse with "Unnotarized Developer ID".
verify="$out/verify.txt"
{
  echo "\$ codesign --verify --deep --strict --verbose=2 \"oort clean.app\""
  codesign --verify --deep --strict --verbose=2 "$app" 2>&1
  echo
  echo "\$ codesign -d --entitlements - \"oort clean.app\""
  codesign -d --entitlements - "$app" 2>&1
  echo
  echo "\$ codesign -dvv \"oort clean.app\" (selected lines)"
  codesign -dvv "$app" 2>&1 | grep -E "^(Identifier|Format|CodeDirectory|Authority|Timestamp|TeamIdentifier|Runtime Version)" || true
  echo
  echo "\$ codesign --verify --verbose=2 \"$(basename "$dmg")\""
  codesign --verify --verbose=2 "$dmg" 2>&1
  echo
  echo "\$ spctl -a -vv \"oort clean.app\""
  spctl -a -vv "$app" 2>&1 || true
  echo
  echo "\$ spctl -a -vv -t open --context context:primary-signature \"$(basename "$dmg")\""
  spctl -a -vv -t open --context context:primary-signature "$dmg" 2>&1 || true
  if [ "$notarize" = yes ]; then
    echo
    echo "\$ xcrun stapler validate \"$(basename "$dmg")\""
    xcrun stapler validate "$dmg" 2>&1 || true
    echo
    echo "\$ xcrun stapler validate \"oort clean.app\""
    xcrun stapler validate "$app" 2>&1 || true
  fi
} > "$verify"
cat "$verify"

# A notarised build must pass Gatekeeper as notarised; anything else stops here.
if [ "$notarize" = yes ]; then
  spctl -a -vv "$app" 2>&1 | grep -q "source=Notarized Developer ID" \
    || { echo "spctl does not accept the app as notarised" >&2; exit 1; }
  spctl -a -vv -t open --context context:primary-signature "$dmg" 2>&1 | grep -q "source=Notarized Developer ID" \
    || { echo "spctl does not accept the DMG as notarised" >&2; exit 1; }
fi

# The budgets of the signed app and the DMG (scripts/budgets.tsv), before the feed and BUILD.txt. A miss fails here.
if [ -n "$test_feed" ]; then
  echo "Budgets: not run, a test feed build is refused by them by design"
else
  scripts/budgets.sh --app "$app" --dmg "$dmg" || { echo "The build breaks a budget (above). It is not a release." >&2; exit 1; }
fi

# The update feed for this DMG, only for a notarised build: Sparkle refuses nothing that Gatekeeper would, but a feed
# must never offer a DMG that macOS would block. The key's public half must be the one in the app, or every copy
# would refuse the update.
appcast_status="not written (not notarised)"
[ -z "$test_feed" ] || appcast_status="not written (a test feed build)"
if [ "$notarize" = yes ] && [ -z "$test_feed" ]; then
  bin="build/DD/SourcePackages/artifacts/sparkle/Sparkle/bin"
  [ -x "$bin/generate_appcast" ] || { echo "No Sparkle tools at $bin" >&2; exit 1; }
  [ -n "$appcast_prefix" ] || appcast_prefix="https://github.com/matyasrathonyi/oort-clean/releases/download/v$version/"
  case "$appcast_prefix" in */) ;; *) appcast_prefix="$appcast_prefix/" ;; esac
  app_key="$(plutil -extract SUPublicEDKey raw -o - "$app/Contents/Info.plist")"
  key="$(timeout 120 "$bin/generate_keys" --account "$sparkle_account" -p 2>/dev/null | tail -1 || true)"
  [ -n "$key" ] && [ "$key" = "$app_key" ] \
    || { echo "The keychain's EdDSA key (account $sparkle_account) is missing or is not the app's SUPublicEDKey" >&2; exit 1; }
  feed_in="$(mktemp -d "${TMPDIR:-/tmp}/oortclean-appcast.XXXXXX")"
  tmp_paths+=("$feed_in")
  ditto "$dmg" "$feed_in/$(basename "$dmg")"
  # The keychain item trusts only generate_keys, which made it; any other tool would raise a keychain question that
  # nobody may be there to answer. So generate_keys exports the key into a new private folder (umask 077) for the two
  # tools that sign and check, and the folder is removed as soon as they are done, also on failure. The key is never
  # printed. (generate_keys refuses to write to a path that exists, so a pipe cannot carry it.)
  key_dir="$(umask 077; mktemp -d "${TMPDIR:-/tmp}/oortclean-key.XXXXXX")"
  tmp_paths+=("$key_dir")
  (umask 077; timeout 120 "$bin/generate_keys" --account "$sparkle_account" -x "$key_dir/key" >/dev/null 2>&1) \
    || { echo "The keychain's EdDSA key (account $sparkle_account) could not be read" >&2; exit 1; }
  timeout 600 "$bin/generate_appcast" --ed-key-file "$key_dir/key" --download-url-prefix "$appcast_prefix" \
    --maximum-deltas 0 --link "https://oortclean.com" -o "$out/appcast.xml" "$feed_in"
  rm -rf "$feed_in"
  # generate_appcast can leave an item unsigned without failing; a feed is accepted only fully signed.
  enclosures="$(grep -c '<enclosure ' "$out/appcast.xml" || true)"
  signed="$(grep -c '<enclosure [^>]*sparkle:edSignature="' "$out/appcast.xml" || true)"
  [ "$enclosures" = 1 ] && [ "$signed" = 1 ] || { echo "appcast.xml: $enclosures item(s), $signed signed" >&2; exit 1; }
  grep -q 'sparkle-signatures:' "$out/appcast.xml" || { echo "appcast.xml itself is not signed" >&2; exit 1; }
  sig="$(sed -n -E 's/.*sparkle:edSignature="([^"]+)".*/\1/p' "$out/appcast.xml" | head -1)"
  "$bin/sign_update" --ed-key-file "$key_dir/key" --verify "$dmg" "$sig" >/dev/null 2>&1 \
    || { echo "The DMG's EdDSA signature does not verify" >&2; exit 1; }
  rm -rf "$key_dir"
  grep -q "url=\"$appcast_prefix$(basename "$dmg")\"" "$out/appcast.xml" || { echo "appcast.xml names another address" >&2; exit 1; }
  appcast_status="appcast.xml, signed, DMG at $appcast_prefix$(basename "$dmg")"
  echo "Feed: $appcast_status"
fi

app_kb="$(du -sk "$app" | cut -f1)"
dmg_bytes="$(stat -f %z "$dmg")"
{
  if [ -n "$test_feed" ]; then
    echo "TEST FEED BUILD, never to be released: its updater asks $test_feed."
  fi
  if [ "$notarize" = yes ]; then
    echo "oort clean $version ($build_number), built locally. Notarised and stapled, not published."
  else
    echo "oort clean $version ($build_number), built locally. Not notarised, not stapled, not published."
  fi
  echo "Commit: $commit"
  echo "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Identity: $identity"
  echo "Bundle id: $bundle_id"
  echo "Notarisation: $notary_status${notary_id:+ (submission $notary_id)}"
  echo "Update feed: $appcast_status"
  echo "App on disk: $app_kb KB"
  echo "DMG: $(basename "$dmg"), $dmg_bytes bytes"
  echo "SHA-256: $(cut -d' ' -f1 "$out/SHA256SUMS.txt")"
  echo
  echo "Verification:"
  cat "$verify"
} > "$out/BUILD.txt"
finished=yes
echo "Done: $dmg ($dmg_bytes bytes, $notary_status)"

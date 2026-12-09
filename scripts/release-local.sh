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
#
# Steps: refuse a tree with changes; build the released target through scripts/check-release.sh (which proves the
# binary holds no Dev code); copy the app; set its build number from the commit count; sign it with the hardened
# runtime, a secure timestamp and no entitlements; build a plain DMG (the app and a link to /Applications); sign
# the DMG; notarise the DMG with Apple and staple the ticket to the DMG and to the app copy; write SHA-256 checksums
# (after stapling, which changes the DMG) and BUILD.txt; verify. The signing key is used through the keychain and the
# API key by its path; neither is read by this script, printed or exported, and neither path is written anywhere.
#
# The API key: --notary-key or OORTCLEAN_NOTARY_KEY (the .p8 file, kept outside the repository), its key id from
# --notary-key-id, OORTCLEAN_NOTARY_KEY_ID or the file name AuthKey_<id>.p8, and --notary-issuer or
# OORTCLEAN_NOTARY_ISSUER. Or a profile stored once with `xcrun notarytool store-credentials`: --notary-profile or
# OORTCLEAN_NOTARY_PROFILE. With neither, or with --no-notarize, the DMG is signed but not notarised, and BUILD.txt
# says so.

set -euo pipefail
cd "$(dirname "$0")/.."
repo="$(pwd)"

out="$repo/build/release-local"
identity="${OORTCLEAN_SIGN_IDENTITY:-Developer ID Application}"
notary_key="${OORTCLEAN_NOTARY_KEY:-}"
notary_key_id="${OORTCLEAN_NOTARY_KEY_ID:-}"
notary_issuer="${OORTCLEAN_NOTARY_ISSUER:-}"
notary_profile="${OORTCLEAN_NOTARY_PROFILE:-}"
notarize=auto
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="${2:?--out needs a folder}"; shift ;;
    --identity) identity="${2:?--identity needs a name}"; shift ;;
    --notary-key) notary_key="${2:?--notary-key needs a file}"; shift ;;
    --notary-key-id) notary_key_id="${2:?--notary-key-id needs an id}"; shift ;;
    --notary-issuer) notary_issuer="${2:?--notary-issuer needs an id}"; shift ;;
    --notary-profile) notary_profile="${2:?--notary-profile needs a name}"; shift ;;
    --no-notarize) notarize=no ;;
    -h|--help) sed -n '5,23p' "$0"; exit 0 ;;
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

scripts/check-release.sh

built="build/DD/Build/Products/Release/oort clean.app"
[ -d "$built" ] || { echo "No release app at $built" >&2; exit 1; }

mkdir -p "$out"
app="$out/oort clean.app"
rm -rf "$app"
ditto "$built" "$app"

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$app/Contents/Info.plist"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
[ "$bundle_id" = "com.oortdrive.clean" ] || { echo "Unexpected bundle id: $bundle_id" >&2; exit 1; }

# Sign inside out: nested code first, then the app. No entitlements: the app is not sandboxed (README) and uses no
# capability the hardened runtime withholds (no JIT, no unsigned libraries, no Apple events, no camera or microphone).
# A codesign that waits longer than 120 s is taken as a keychain prompt and stopped.
sign() {
  timeout 120 codesign --force --options runtime --timestamp --sign "$identity" "$@"
}
while IFS= read -r -d '' nested; do
  sign "$nested"
done < <(find "$app/Contents" -depth \( -name "*.framework" -o -name "*.dylib" -o -name "*.bundle" -o -name "*.xpc" -o -name "*.app" \) -print0)
sign "$app"

# The DMG: the app and a link to /Applications, nothing else.
dmg="$out/oort-clean-$version-$build_number.dmg"
stage="$(mktemp -d "${TMPDIR:-/tmp}/oortclean-dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/oort clean.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -quiet -volname "oort clean" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$dmg"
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

app_kb="$(du -sk "$app" | cut -f1)"
dmg_bytes="$(stat -f %z "$dmg")"
{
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
  echo "App on disk: $app_kb KB"
  echo "DMG: $(basename "$dmg"), $dmg_bytes bytes"
  echo "SHA-256: $(cut -d' ' -f1 "$out/SHA256SUMS.txt")"
  echo
  echo "Verification:"
  cat "$verify"
} > "$out/BUILD.txt"
echo "Done: $dmg ($dmg_bytes bytes, $notary_status)"

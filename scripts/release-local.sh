#!/bin/bash
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Builds a Developer ID signed oort clean and a signed DMG on this Mac, for local use only. It does not notarise,
# staple, upload, tag or publish anything. See docs/RELEASE.md.
#
#   scripts/release-local.sh [--out <folder>] [--identity "<Developer ID Application: ...>"]
#
# Steps: refuse a tree with changes; build the released target through scripts/check-release.sh (which proves the
# binary holds no Dev code); copy the app; set its build number from the commit count; sign it with the hardened
# runtime, a secure timestamp and no entitlements; build a plain DMG (the app and a link to /Applications); sign
# the DMG; write SHA-256 checksums and BUILD.txt; verify. The signing key is used through the keychain and never
# read, printed or exported.

set -euo pipefail
cd "$(dirname "$0")/.."
repo="$(pwd)"

out="$repo/build/release-local"
identity="${OORTCLEAN_SIGN_IDENTITY:-Developer ID Application}"
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="${2:?--out needs a folder}"; shift ;;
    --identity) identity="${2:?--identity needs a name}"; shift ;;
    -h|--help) sed -n '5,14p' "$0"; exit 0 ;;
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

# Checksums, from inside the folder so the file names are bare.
(cd "$out" && shasum -a 256 "$(basename "$dmg")" > SHA256SUMS.txt)

# Verification. spctl is expected to refuse: the app is not notarised.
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
} > "$verify"
cat "$verify"

app_kb="$(du -sk "$app" | cut -f1)"
dmg_bytes="$(stat -f %z "$dmg")"
{
  echo "oort clean $version ($build_number), built locally. Not notarised, not stapled, not published."
  echo "Commit: $commit"
  echo "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Identity: $identity"
  echo "Bundle id: $bundle_id"
  echo "App on disk: $app_kb KB"
  echo "DMG: $(basename "$dmg"), $dmg_bytes bytes"
  echo "SHA-256: $(cut -d' ' -f1 "$out/SHA256SUMS.txt")"
  echo
  echo "Verification:"
  cat "$verify"
} > "$out/BUILD.txt"
echo "Done: $dmg ($dmg_bytes bytes)"

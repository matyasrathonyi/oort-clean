#!/bin/bash
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Trims Sparkle.framework inside a built oort clean to what the app uses, and signs what it changed again.
#
#   scripts/trim-sparkle.sh <oort clean.app> [<signing identity, "-" for ad hoc>]
#
# Removed: the XPC services (Sparkle's docs: only sandboxed apps need them; this app is not sandboxed), the headers
# and module map (for building, not running), every localisation but Base and en (the app is in English), and the
# Intel half of each binary (the app is built for Apple silicon only). What stays: the framework, Autoupdate (which
# replaces the app after it quits) and Updater.app (which shows progress while it does). Run by the Xcode build of the
# released target (project.yml) and again by scripts/release-local.sh; running it twice changes nothing. Checked by
# scripts/budgets.sh (embed lines of scripts/budgets.tsv). See docs/RELEASE.md, "Updates".

set -euo pipefail
app="${1:?usage: trim-sparkle.sh <app> [identity]}"
identity="${2:-}"
f="$app/Contents/Frameworks/Sparkle.framework"
[ -d "$f" ] || { echo "No Sparkle.framework in $app" >&2; exit 1; }
b="$f/Versions/B"
[ -d "$b" ] || { echo "Sparkle.framework has no Versions/B" >&2; exit 1; }

changed=0
for part in XPCServices Headers PrivateHeaders Modules; do
  for p in "$b/$part" "$f/$part"; do
    if [ -e "$p" ] || [ -L "$p" ]; then rm -rf "$p"; changed=1; fi
  done
done
while IFS= read -r -d '' l; do
  rm -rf "$l"; changed=1
done < <(find "$f" -type d -name '*.lproj' ! -name Base.lproj ! -name en.lproj -prune -print0)
for bin in "$b/Sparkle" "$b/Autoupdate" "$b/Updater.app/Contents/MacOS/Updater"; do
  [ -f "$bin" ] || { echo "Sparkle part missing: ${bin#"$app/"}" >&2; exit 1; }
  if [ "$(lipo -archs "$bin")" != arm64 ]; then
    lipo "$bin" -thin arm64 -output "$bin.arm64"
    mv "$bin.arm64" "$bin"
    changed=1
  fi
done

# Inside out: the helpers, then the framework. Only when something changed or a signature no longer holds.
if [ -n "$identity" ]; then
  if [ "$changed" = 1 ] || ! codesign --verify --deep --strict "$f" 2>/dev/null; then
    for code in "$b/Autoupdate" "$b/Updater.app" "$f"; do
      codesign --force --sign "$identity" "$code"
    done
  fi
fi
echo "Sparkle trimmed: $(du -sk "$f" | cut -f1) KB"

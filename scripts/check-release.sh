#!/bin/bash
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Builds the released app (target OortClean, Release) and proves it holds no Dev code: no symbol of the Dev module,
# no dummy data, no dev window. See docs/DEV.md.

set -euo pipefail
cd "$(dirname "$0")/.."
dd="build/DD"
# How long to wait for the shared build lock, which other builds on the same Mac hold too. OORTCLEAN_LOCK_WAIT.
wait="${OORTCLEAN_LOCK_WAIT:-3600}"

lockf -k -t "$wait" /tmp/xcodebuild.lock xcodegen generate --quiet
lockf -k -t "$wait" /tmp/xcodebuild.lock xcodebuild -project OortClean.xcodeproj -scheme OortClean \
  OORTCLEAN_COMMIT="$(git rev-parse --short=12 HEAD 2>/dev/null)" \
  -configuration Release -derivedDataPath "$dd" -quiet build

bin="$dd/Build/Products/Release/oort clean.app/Contents/MacOS/oort clean"
[ -f "$bin" ] || { echo "No release binary at $bin" >&2; exit 1; }

fail=0
for word in OortCleanDev DummyDisk DummyEngine DummySession DevSettings DevPanel "dev-self-check" "com.oortdrive.clean.dev"; do
  if strings -a "$bin" | grep -q -F "$word" || nm -a "$bin" 2>/dev/null | grep -q -F "$word"; then
    echo "The release binary contains: $word" >&2
    fail=1
  fi
done
[ "$fail" = 0 ] && echo "Release check: no Dev code in $bin"
exit "$fail"

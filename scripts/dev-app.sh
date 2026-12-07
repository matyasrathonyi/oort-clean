#!/bin/bash
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Builds the Dev build of oort clean ("oort clean Dev") and launches it. See docs/DEV.md.
#
#   scripts/dev-app.sh                  build, check, launch in dummy mode (the default)
#   scripts/dev-app.sh --dummy          the same
#   scripts/dev-app.sh --real           launch on this Mac's real files (same engine and undo as the released app)
#   scripts/dev-app.sh --scenario developer
#   scripts/dev-app.sh --build-only     build and check, do not launch
#   scripts/dev-app.sh --no-build --app <path to oort clean Dev.app>   launch a bundle built earlier
#
# Before it launches, the built app checks itself (--dev-self-check): in dummy mode it must answer with the dummy
# engine and session and no real one. The launch stops if that check fails.

set -euo pipefail
cd "$(dirname "$0")/.."

mode=--dummy
scenario=""
build=1
launch=1
dd="build/DD"
app=""

while [ $# -gt 0 ]; do
  case "$1" in
    --dummy) mode=--dummy ;;
    --real) mode=--real ;;
    --scenario) scenario="${2:?--scenario needs a name}"; shift ;;
    --build-only) launch=0 ;;
    --no-build) build=0 ;;
    --app) app="${2:?--app needs a path}"; shift ;;
    -h|--help) sed -n '5,16p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

[ -n "$app" ] || app="$dd/Build/Products/Release/oort clean Dev.app"

if [ "$build" = 1 ]; then
  lockf -k -t 900 /tmp/xcodebuild.lock xcodegen generate --quiet
  lockf -k -t 900 /tmp/xcodebuild.lock xcodebuild -project OortClean.xcodeproj -scheme OortCleanDevApp \
    OORTCLEAN_COMMIT="$(git rev-parse --short=12 HEAD 2>/dev/null)" \
    -configuration Release -derivedDataPath "$dd" -quiet build
fi

[ -d "$app" ] || { echo "No Dev app at $app" >&2; exit 1; }

# A stable signature, so a Full Disk Access grant survives a rebuild. An ad hoc signature ties the grant to one exact
# build, and macOS then refuses the next one while System Settings still shows the switch on. Uses the first Apple
# Development certificate in the keychain, or the one named in OORTCLEAN_DEV_SIGN. Set it to "-" to stay ad hoc.
if [ "$build" = 1 ]; then
  identity="${OORTCLEAN_DEV_SIGN:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/{print $2; exit}')}"
  if [ -n "$identity" ] && [ "$identity" != "-" ]; then
    codesign --force --deep --options runtime --timestamp=none -s "$identity" "$app"
    echo "signed: Apple Development"
  else
    echo "signed: ad hoc (Full Disk Access will not survive a rebuild)"
  fi
fi
bin="$app/Contents/MacOS/oort clean Dev"
args=("$mode")
[ -z "$scenario" ] || args+=(--scenario "$scenario")

"$bin" --dev-self-check "${args[@]}"

[ "$launch" = 1 ] || exit 0

# One Dev app at a time. Only the Dev build is quit; a released oort clean is never touched.
pkill -f "oort clean Dev.app/Contents/MacOS/oort clean Dev" || true
open -n "$app" --args "${args[@]}"
echo "Launched $app (${args[*]})"

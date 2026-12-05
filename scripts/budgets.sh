#!/bin/bash
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Checks oort clean's budgets (scripts/budgets.tsv) and fails when one is passed. See docs/PERFORMANCE.md, "Budgets".
#
#   scripts/budgets.sh                          build the released app (scripts/check-release.sh), check it
#   scripts/budgets.sh --app <app> [--dmg <dmg>]   check an app built earlier, and a DMG if given
#   scripts/budgets.sh --self-test              plant a daemon, a login item, a prompt key and forbidden words in
#                                               copies, and prove each check fails on them
#   scripts/budgets.sh --runtime --app <app>    launch the app, read the first Map frame and its memory, quit it.
#                                               Opens a window: run it only in a VM guest or on the server iMac,
#                                               never on a development Mac. Needs a saved Map (launch once before).
#
# Without --dmg, the DMG is made in a temporary folder the way scripts/release-local.sh makes it (hdiutil, UDZO,
# zlib level 9), without the signature and the notarisation ticket, which add a few KB.
#
# The static checks run anywhere and open no window: sizes, executables in the bundle, privileged parts, login
# items, entitlements, Info.plist keys, the binary's imports, frameworks and strings, and the sources.

set -euo pipefail
cd "$(dirname "$0")/.."
data="scripts/budgets.tsv"

app=""
dmg=""
mode=static
settle=20
while [ $# -gt 0 ]; do
  case "$1" in
    --app) app="${2:?--app needs a path}"; shift ;;
    --dmg) dmg="${2:?--dmg needs a path}"; shift ;;
    --runtime) mode=runtime ;;
    --self-test) mode=selftest ;;
    --settle) settle="${2:?--settle needs seconds}"; shift ;;
    -h|--help) sed -n '5,19p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# --- the data file ---------------------------------------------------------------------------------------------

entries() { # entries <kind>: the value fields of every line of that kind, one per line, tab separated
  grep -v '^#' "$data" | awk -F'\t' -v k="$1" '$1 == k { $1 = ""; sub(/^\t/, ""); print }' OFS='\t'
}
limit() {
  local v
  v="$(entries limit | awk -F'\t' -v n="$1" '$1 == n { print $2 }')"
  [ -n "$v" ] || { echo "budgets.tsv has no limit $1" >&2; exit 2; }
  echo "$v"
}

fails=0
fail() { echo "FAIL  $*"; fails=$((fails + 1)); }
pass() { echo "ok    $*"; }

# --- checks -----------------------------------------------------------------------------------------------------

check_sources() { # check_sources <root>: Sources/, App/ and project.yml under root
  local root="$1" word why allowed hits n=0 urls
  local places=()
  for p in Sources App project.yml; do [ -e "$root/$p" ] && places+=("$root/$p"); done
  while IFS=$'\t' read -r word why; do
    allowed="$(entries allow-source | awk -F'\t' -v w="$word" '$1 == w { print $2 }')"
    hits="$(grep -r -n -w -F -e "$word" "${places[@]}" 2>/dev/null || true)"
    if [ -n "$allowed" ]; then
      hits="$(printf '%s\n' "$hits" | grep -v -F "$root/$allowed:" || true)"
    fi
    if [ -n "$hits" ]; then
      fail "source names \"$word\" ($why):"
      printf '%s\n' "$hits" | sed "s|^$root/|        |" | head -5
      n=$((n + 1))
    fi
  done < <(entries forbid-source)
  # Elevation (SPEC section 3, rule 9): an administrator's approval only in the one elevation file, which runs fixed
  # commands and never installs a persistent privileged part.
  local elev
  elev="$(entries elevation-file)"
  if [ "$(printf '%s\n' "$elev" | grep -c .)" != 1 ]; then
    fail "budgets.tsv must name exactly one elevation-file"; n=$((n + 1)); elev="(none)"
  fi
  while IFS=$'\t' read -r word why; do
    hits="$(grep -r -n -w -F -e "$word" "${places[@]}" 2>/dev/null | grep -v -F "$root/$elev:" || true)"
    if [ -n "$hits" ]; then
      fail "source names \"$word\" outside $elev ($why):"
      printf '%s\n' "$hits" | sed "s|^$root/|        |" | head -5
      n=$((n + 1))
    fi
  done < <(entries forbid-elevation)
  if [ -f "$root/$elev" ]; then
    while IFS=$'\t' read -r word why; do
      if grep -q -w -F -e "$word" "$root/$elev"; then fail "$elev names \"$word\" ($why)"; n=$((n + 1)); fi
    done < <(entries forbid-in-elevation)
    if grep -q -F -e '\(' "$root/$elev"; then
      fail "$elev builds a string from a value (string interpolation); its commands must be fixed"; n=$((n + 1))
    fi
  fi
  # URLs in Swift sources: only the ones listed.
  urls="$(grep -r -h -o -E --include='*.swift' 'https?://[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "\\)]*' "${places[@]}" 2>/dev/null | sort -u || true)"
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    if ! entries allow-url | grep -q -x -F -e "$u"; then fail "source names a URL not in allow-url: $u"; n=$((n + 1)); fi
  done <<< "$urls"
  [ "$n" -gt 0 ] || pass "sources: no forbidden API, no elevation outside $elev, no URL beyond allow-url"
}

# True when the elevation file exists, so the release binary may hold what only it brings in (an "elevation" entry).
elevation_present() { local f; f="$(entries elevation-file | head -1)"; [ -n "$f" ] && [ -f "$f" ]; }

check_bundle() { # check_bundle <app>
  local a="$1" bin info kb bytes execs n priv logins ents keys k pat sym fw s url
  info="$a/Contents/Info.plist"
  bin="$a/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$info")"
  [ -f "$bin" ] || { fail "no executable in $a"; return; }

  kb="$(du -sk "$a" | cut -f1)"
  bytes=$((kb * 1024))
  if [ "$bytes" -le "$(limit app-bytes)" ]; then pass "app on disk: $kb KB ($bytes bytes), limit $(limit app-bytes) bytes"
  else fail "app on disk: $kb KB ($bytes bytes), over $(limit app-bytes) bytes"; fi

  execs=0
  while IFS= read -r -d '' f; do
    file -b --no-dereference "$f" | head -1 | grep -q 'Mach-O' && execs=$((execs + 1))
  done < <(find "$a" -type f -print0)
  if [ "$execs" -le "$(limit executables)" ]; then pass "executables in the bundle: $execs, limit $(limit executables)"
  else fail "executables in the bundle: $execs, over $(limit executables)"; fi

  # Privileged parts: a bundled daemon, a helper tool for SMJobBless, a system extension.
  priv=0
  for d in Contents/Library/LaunchDaemons Contents/Library/LaunchServices Contents/Library/SystemExtensions \
           Contents/Library/PrivilegedHelperTools; do
    if [ -e "$a/$d" ]; then fail "privileged part in the bundle: $d"; priv=$((priv + 1)); fi
  done
  n="$(find "$a" -name '*.systemextension' -o -name '*.dext' | wc -l | tr -d ' ')"
  if [ "$n" -gt 0 ]; then fail "system extension or driver in the bundle"; priv=$((priv + n)); fi
  [ "$priv" -gt "$(limit privileged-parts)" ] || pass "privileged parts: $priv, limit $(limit privileged-parts)"

  # Login and background items: at most the limit, and only with a switch that registers them.
  logins=0
  for d in Contents/Library/LoginItems Contents/Library/LaunchAgents; do
    [ -d "$a/$d" ] && logins=$((logins + $(find "$a/$d" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')))
  done
  if [ "$logins" -gt "$(limit login-items)" ]; then
    fail "login or background items in the bundle: $logins, over $(limit login-items)"
  elif [ "$logins" -gt 0 ] && [ -z "$(entries allow-source | awk -F'\t' '$1 == "SMAppService"')" ]; then
    fail "login or background items in the bundle: $logins, and no switch registers one (allow-source SMAppService)"
  else
    pass "login or background items in the bundle: $logins, limit $(limit login-items), each behind a switch"
  fi

  # Entitlements.
  ents="$(codesign -d --entitlements - --xml "$a" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)"
  n=0
  if [ -n "$ents" ] && [ "$ents" != "{}" ]; then
    n="$(printf '%s' "$ents" | /usr/bin/python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)))')"
  fi
  if [ "$n" -le "$(limit entitlements)" ]; then pass "entitlements: $n, limit $(limit entitlements)"
  else fail "entitlements: $n, over $(limit entitlements): $ents"; fi

  # Info.plist keys.
  keys="$(plutil -convert json -o - "$info" | /usr/bin/python3 -I -c 'import json,sys; print("\n".join(json.load(sys.stdin)))')"
  n=0
  while IFS=$'\t' read -r pat; do
    while IFS= read -r k; do
      # shellcheck disable=SC2053
      if [[ "$k" == $pat ]]; then fail "Info.plist has $k"; n=$((n + 1)); fi
    done <<< "$keys"
  done < <(entries forbid-plist-key)
  [ "$n" -gt 0 ] || pass "Info.plist: no privileged, prompt or background key"

  # The binary: imports, frameworks, strings, URLs.
  n=0
  local imports libs strs
  imports="$(nm -u "$bin" 2>/dev/null || true)"
  libs="$(otool -L "$bin" | tail -n +2)"
  strs="$(strings -a "$bin")"
  while IFS=$'\t' read -r sym tag; do
    [ "$tag" = elevation ] && elevation_present && continue
    if grep -q -x -F -e "$sym" <<< "$imports"; then fail "binary imports $sym"; n=$((n + 1)); fi
  done < <(entries forbid-symbol)
  while IFS=$'\t' read -r fw tag; do
    [ "$tag" = elevation ] && elevation_present && continue
    if grep -q -F -e "/$fw.framework/" <<< "$libs"; then fail "binary links $fw.framework"; n=$((n + 1)); fi
  done < <(entries forbid-framework)
  while IFS=$'\t' read -r s tag; do
    [ "$tag" = elevation ] && elevation_present && continue
    if grep -q -F -e "$s" <<< "$strs"; then fail "binary contains the text \"$s\""; n=$((n + 1)); fi
  done < <(entries forbid-string)
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    if ! entries allow-url | grep -q -x -F -e "$url"; then fail "binary names a URL not in allow-url: $url"; n=$((n + 1)); fi
  done < <(grep -o -E 'https?://[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "\\)]*' <<< "$strs" | sort -u)
  [ "$n" -gt 0 ] || pass "binary: no forbidden import, framework or text; URLs only from allow-url"
}

check_dmg() { # check_dmg <dmg> <label>
  local b
  b="$(stat -f %z "$1")"
  if [ "$b" -le "$(limit dmg-bytes)" ]; then pass "download ($2): $b bytes, limit $(limit dmg-bytes)"
  else fail "download ($2): $b bytes, over $(limit dmg-bytes)"; fi
}

make_dmg() { # make_dmg <app> <folder>: the DMG as release-local.sh builds it, unsigned
  local stage="$2/stage"
  mkdir -p "$stage"
  ditto "$1" "$stage/oort clean.app"
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname "oort clean" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
    "$2/oort-clean.dmg"
  echo "$2/oort-clean.dmg"
}

# --- runtime: a guest or the iMac only ------------------------------------------------------------------------

runtime() {
  local a="$1" bin name pid logf start frame marks extra mb
  bin="$a/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$a/Contents/Info.plist")"
  name="$(basename "$bin")"
  if pgrep -x "$name" >/dev/null; then echo "$name is already running; quit it first" >&2; exit 2; fi
  logf="$(mktemp "${TMPDIR:-/tmp}/oortclean-launch.XXXXXX")"
  start="$(date '+%Y-%m-%d %H:%M:%S')"
  open -n "$a"
  # The first Map frame is logged once, by the app itself (MapView.swift). Wait at most 30 s for it.
  for _ in $(seq 1 30); do
    sleep 1
    log show --style compact --start "$start" \
      --predicate 'subsystem == "com.oortdrive.clean" AND category == "launch"' > "$logf" 2>/dev/null || true
    grep -q "first map frame:" "$logf" && break
  done
  pid="$(pgrep -n -x "$name" || true)"
  frame="$(grep -o 'first map frame: [0-9.]*' "$logf" | head -1 | awk '{print $4}')"
  if [ -z "$frame" ]; then fail "no first Map frame logged in 30 s (is there a saved Map? see --help)"
  elif awk -v f="$frame" -v l="$(limit first-map-frame-ms)" 'BEGIN { exit !(f <= l) }'; then
    pass "launch to the first Map frame: $frame ms, limit $(limit first-map-frame-ms) ms"
  else fail "launch to the first Map frame: $frame ms, over $(limit first-map-frame-ms) ms"; fi

  # Marks before the first frame: only the listed ones.
  marks="$(sed -n '1,/first map frame:/p' "$logf" | grep -o '[A-Za-z][A-Za-z ]*: [0-9.]* ms after process start' \
    | sed 's/: [0-9.]* ms after process start//' | grep -v '^first map frame$' || true)"
  echo "      marks: $(printf '%s' "$marks" | tr '\n' ',' | sed 's/,/, /g')"
  extra="$(printf '%s\n' "$marks" | grep -v -x -F -f <(entries mark) | grep . || true)"
  if [ -n "$extra" ]; then fail "new work before the first Map frame: $extra"; else pass "nothing new before the first Map frame"; fi

  # Memory with the window open and the Map shown, after the scan settles.
  if [ -n "$pid" ]; then
    sleep "$settle"
    mb="$(footprint -f bytes --noCategories -p "$pid" 2>/dev/null | grep -o 'Footprint: [0-9]* B' | awk '{printf "%.1f", $2 / 1048576}')"
    if [ -z "$mb" ]; then fail "footprint could not read the app"
    elif awk -v m="$mb" -v l="$(limit memory-map-mb)" 'BEGIN { exit !(m <= l) }'; then
      pass "memory with the Map shown, ${settle} s after launch: $mb MB, limit $(limit memory-map-mb) MB"
    else fail "memory with the Map shown, ${settle} s after launch: $mb MB, over $(limit memory-map-mb) MB"; fi
    kill "$pid" 2>/dev/null || true
  fi
  rm -f "$logf"
}

# --- self-test: every check must fail on a planted part --------------------------------------------------------

selftest() {
  local a="$1" t before out
  t="$(mktemp -d "${TMPDIR:-/tmp}/oortclean-budgets.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -rf '$t'" EXIT
  expect() { # expect <description> <grep pattern> <command...>
    local what="$1" pat="$2"; shift 2
    out="$("$@" 2>&1 || true)"
    if grep -q -e "$pat" <<< "$out"; then echo "ok    self-test: $what is caught"
    else echo "FAIL  self-test: $what is not caught"; selftest_fails=$((selftest_fails + 1)); fi
  }
  allowed() { # allowed <description> <grep pattern> <command...>: the command must pass, printing the pattern
    local what="$1" pat="$2"; shift 2
    out="$("$@" 2>&1 || true)"
    if grep -q -e "$pat" <<< "$out" && ! grep -q '^FAIL' <<< "$out"; then echo "ok    self-test: $what is allowed"
    else echo "FAIL  self-test: $what is refused"; selftest_fails=$((selftest_fails + 1)); fi
  }
  selftest_fails=0
  for planted in daemon login-item two-login-items prompt-key helper-tool; do
    rm -rf "$t/app.app"; ditto "$a" "$t/app.app"
    case "$planted" in
      daemon) mkdir -p "$t/app.app/Contents/Library/LaunchDaemons"
              echo '<plist/>' > "$t/app.app/Contents/Library/LaunchDaemons/com.example.planted.plist"
              expect "a planted launch daemon" "privileged part in the bundle" check_bundle_only "$t/app.app" ;;
      login-item) mkdir -p "$t/app.app/Contents/Library/LoginItems/Planted.app"
              expect "a planted login item with no switch" "no switch registers one" check_bundle_only "$t/app.app" ;;
      two-login-items) mkdir -p "$t/app.app/Contents/Library/LoginItems/A.app" "$t/app.app/Contents/Library/LaunchAgents"
              echo '<plist/>' > "$t/app.app/Contents/Library/LaunchAgents/com.example.planted.plist"
              expect "two planted background items" "over $(limit login-items)" check_bundle_only "$t/app.app" ;;
      prompt-key) plutil -insert NSAppleEventsUsageDescription -string planted "$t/app.app/Contents/Info.plist"
              expect "a planted Automation prompt key" "Info.plist has NSAppleEventsUsageDescription" check_bundle_only "$t/app.app" ;;
      helper-tool) mkdir -p "$t/app.app/Contents/Library/LaunchServices"
              cp /usr/bin/true "$t/app.app/Contents/Library/LaunchServices/com.example.helper"
              expect "a planted privileged helper tool" "privileged part in the bundle" check_bundle_only "$t/app.app"
              expect "a second executable" "executables in the bundle: 2," check_bundle_only "$t/app.app" ;;
    esac
  done
  # Sources: a planted forbidden word and an unlisted URL.
  mkdir -p "$t/src/Sources/X"
  printf 'import ServiceManagement\nlet ok = SMJobBless(nil, nil, nil, nil)\n' > "$t/src/Sources/X/a.swift"
  printf 'let u = URL(string: "https://example.com/track")!\n' > "$t/src/Sources/X/b.swift"
  printf 'let s = "do shell script \\"x\\" with administrator privileges"\n' > "$t/src/Sources/X/c.swift"
  expect "SMJobBless in a source" 'source names "SMJobBless"' check_sources_only "$t/src"
  expect "an unlisted URL in a source" "URL not in allow-url: https://example.com/track" check_sources_only "$t/src"
  expect "osascript's administrator dialog outside the elevation file" 'source names "with administrator privileges" outside' check_sources_only "$t/src"
  printf 'let s = SMAppService.daemon(plistName: "com.example.planted.plist")\n' > "$t/src/Sources/X/d.swift"
  expect "SMAppService.daemon in a source" 'source names "daemon(plistName"' check_sources_only "$t/src"
  # The elevation file: elevation is allowed there, with fixed commands only and nothing that installs.
  local elev
  elev="$(entries elevation-file)"
  mkdir -p "$t/ok/Sources/X" "$(dirname "$t/ok/$elev")"
  printf 'let purge = "do shell script \\"/usr/sbin/purge\\" with administrator privileges"\nlet tool = "/usr/bin/osascript"\n' > "$t/ok/$elev"
  allowed "a fixed elevated command in the elevation file" "sources: no forbidden API, no elevation outside" check_sources_only "$t/ok"
  printf 'let other = "do shell script \\"/usr/sbin/purge\\" with administrator privileges"\n' > "$t/ok/Sources/X/a.swift"
  expect "the same elevation in any other file" 'source names "with administrator privileges" outside' check_sources_only "$t/ok"
  rm "$t/ok/Sources/X/a.swift"
  printf 'let load = "do shell script \\"/bin/launchctl bootstrap system /Library/LaunchDaemons/x.plist\\" with administrator privileges"\n' >> "$t/ok/$elev"
  expect "a launch daemon installed by the elevation file" 'names "/Library/LaunchDaemons"' check_sources_only "$t/ok"
  expect "launchctl in the elevation file" 'names "launchctl"' check_sources_only "$t/ok"
  printf 'func run(_ p: String) -> String { "do shell script \\"rm -rf \\(p)\\" with administrator privileges" }\n' >> "$t/ok/$elev"
  expect "a command built from a value in the elevation file" "string interpolation" check_sources_only "$t/ok"
  # A DMG over the limit.
  mkfile -n "$(( $(limit dmg-bytes) + 1 ))" "$t/big.dmg"
  expect "a DMG over the limit" "over $(limit dmg-bytes)" check_dmg_only "$t/big.dmg"
  [ "$selftest_fails" = 0 ] && echo "Self-test: every planted part was caught." || { echo "Self-test: $selftest_fails not caught."; exit 1; }
}
check_bundle_only() { fails=0; check_bundle "$1"; }
check_sources_only() { fails=0; check_sources "$1"; }
check_dmg_only() { fails=0; check_dmg "$1" planted; }

# --- main -------------------------------------------------------------------------------------------------------

if [ -z "$app" ]; then
  [ "$mode" = runtime ] && { echo "--runtime needs --app" >&2; exit 2; }
  scripts/check-release.sh >/dev/null
  app="build/DD/Build/Products/Release/oort clean.app"
fi
[ -d "$app" ] || { echo "No app at $app" >&2; exit 1; }

case "$mode" in
  selftest) selftest "$app"; exit 0 ;;
  runtime) runtime "$app" ;;
  static)
    echo "Budgets for $app (commit $(git rev-parse --short HEAD), $(date '+%Y-%m-%d %H:%M'))"
    check_sources "$(pwd)"
    check_bundle "$app"
    if [ -n "$dmg" ]; then check_dmg "$dmg" "$(basename "$dmg")"
    else
      tmp="$(mktemp -d "${TMPDIR:-/tmp}/oortclean-dmg.XXXXXX")"
      trap 'rm -rf "$tmp"' EXIT
      check_dmg "$(make_dmg "$app" "$tmp")" "unsigned, made as release-local.sh makes it"
    fi
    echo "Not checked here: memory with the Map shown and launch to the first Map frame. In a guest or on the iMac:"
    echo "  scripts/budgets.sh --runtime --app \"<path to oort clean.app>\""
    ;;
esac

if [ "$fails" -gt 0 ]; then echo "$fails budget(s) passed."; exit 1; fi
echo "Every budget checked here holds."

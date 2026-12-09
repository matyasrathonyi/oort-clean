#!/bin/bash
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Checks oort clean's budgets (scripts/budgets.tsv) and fails when one is passed. See docs/PERFORMANCE.md, "Budgets".
#
#   scripts/budgets.sh                          build the released app (scripts/check-release.sh), check it
#   scripts/budgets.sh --app <app> [--dmg <dmg>]   check an app built earlier, and a DMG if given
#   scripts/budgets.sh --self-test              plant a daemon, a login item, a prompt key, forbidden words and every
#                                               known way around the elevation pin in copies, and prove each check
#                                               fails on them
#   scripts/budgets.sh --runtime --app <app>    launch the app, read the first Map frame and its memory, quit it.
#                                               Opens a window: run it only in a VM guest or on the server iMac,
#                                               never on a development Mac. Needs a saved Map (launch once before).
#   scripts/budgets.sh --agent [--app <app>]    run the menu bar part's binary from the bundle for 70 s with its
#                                               --measure-usage flag (menu closed), twice at once: the free space in
#                                               the bar and the icon only, and check its memory, CPU and wakeups. It
#                                               shows a status item, opens no window and raises no prompt; it is not
#                                               registered as a login item, and it quits by itself.
#
# Without --dmg, the DMG is made in a temporary folder the way scripts/release-local.sh makes it (hdiutil, ULMO,
# LZMA), without the signatures and the notarisation ticket, which add some tens of KB.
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
    --agent) mode=agent ;;
    --settle) settle="${2:?--settle needs seconds}"; shift ;;
    -h|--help) sed -n '5,25p' "$0"; exit 0 ;;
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
    hits="$(find_word "$word" "${places[@]}")"
    if [ -n "$allowed" ]; then
      hits="$(printf '%s\n' "$hits" | grep -v -F "$root/$allowed:" || true)"
    fi
    if [ -n "$hits" ]; then
      fail "source names \"$word\" ($why):"
      printf '%s\n' "$hits" | sed "s|^$root/|        |" | head -5
      n=$((n + 1))
    fi
  done < <(entries forbid-source)
  # Elevation (SPEC section 3, rule 9): an administrator's approval only in the one elevation file, whose SHA-256 is
  # pinned here, so any change to it is a change to a budget line. It runs three fixed lines and installs nothing.
  local elev pin line
  line="$(entries elevation-file)"
  if [ "$(printf '%s\n' "$line" | grep -c .)" != 1 ]; then
    fail "budgets.tsv must name exactly one elevation-file"; n=$((n + 1)); line="(none)"
  fi
  elev="$(printf '%s' "$line" | cut -f1)"
  pin="$(printf '%s' "$line" | cut -f2 -s)"
  while IFS=$'\t' read -r word why; do
    hits="$(find_word "$word" "${places[@]}" | grep -v -F "$root/$elev:" || true)"
    if [ -n "$hits" ]; then
      fail "source names \"$word\" outside $elev ($why):"
      printf '%s\n' "$hits" | sed "s|^$root/|        |" | head -5
      n=$((n + 1))
    fi
  done < <(entries forbid-elevation)
  # The elevation file's own names, in code (comments and literals taken out): only inside its folder.
  local folder f
  while IFS=$'\t' read -r word folder why; do
    while IFS= read -r -d '' f; do
      case "${f#"$root/"}" in "$folder"*) continue ;; esac
      if code_only "$f" | grep -q -E -e "$(word_pattern "$word")"; then
        fail "${f#"$root/"} names \"$word\" outside $folder ($why)"; n=$((n + 1))
      fi
    done < <(find "${places[@]}" -name '*.swift' -type f -print0 2>/dev/null)
  done < <(entries confine)
  if [ -f "$root/$elev" ]; then
    local sum code
    sum="$(shasum -a 256 "$root/$elev" | cut -d' ' -f1)"
    if [ "$sum" != "$pin" ]; then
      fail "$elev changed: its SHA-256 is $sum, budgets.tsv pins ${pin:-nothing}. Read the change, then pin the new sum"
      n=$((n + 1))
    fi
    while IFS=$'\t' read -r word why; do
      if [ -n "$(find_word "$word" "$root/$elev")" ]; then fail "$elev names \"$word\" ($why)"; n=$((n + 1)); fi
    done < <(entries forbid-in-elevation)
    if grep -q -F -e '\' "$root/$elev"; then
      fail "$elev has a backslash: string interpolation (\\( or \\#( in a raw string) or an escape; its lines must be fixed"
      n=$((n + 1))
    fi
    code="$(code_only "$root/$elev")"
    while IFS=$'\t' read -r word why; do
      if grep -q -F -e "$word" <<< "$code"; then fail "$elev code has \"$word\" ($why)"; n=$((n + 1)); fi
    done < <(entries forbid-in-elevation-code)
    # Exactly the listed number of script lines, each one constant of its own: a private let, one raw literal.
    local want got shaped
    want="$(entries elevation-lines | head -1)"
    got="$(grep -v -E '^[[:space:]]*//' "$root/$elev" | grep -o -F 'do shell script' | grep -c . || true)"
    shaped="$(grep -c -E '^    private static let [A-Za-z]+Script = #"do shell script "/usr/bin/env -i [^"]*" with prompt "[^"]*" with administrator privileges"#$' "$root/$elev" || true)"
    if [ "$got" != "$want" ] || [ "$shaped" != "$want" ]; then
      fail "$elev holds $got script lines, $shaped of them a private constant of the fixed shape; budgets.tsv allows $want"
      n=$((n + 1))
    fi
  fi
  # URLs in Swift sources: only the ones listed.
  urls="$(grep -r -h -o -E --include='*.swift' 'https?://[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "\\)]*' "${places[@]}" 2>/dev/null | sort -u || true)"
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    if ! entries allow-url | grep -q -x -F -e "$u"; then fail "source names a URL not in allow-url: $u"; n=$((n + 1)); fi
  done <<< "$urls"
  [ "$n" -gt 0 ] || pass "sources: no forbidden API, no elevation outside $elev (pinned, unchanged), no URL beyond allow-url"
}

# A word as grep -E reads it: whole word; a trailing * matches any word that starts with it (Authorization*).
word_pattern() {
  local w="${1%\*}" e
  e="$(printf '%s' "$w" | sed 's/[][\.^$*+?(){}|]/\\&/g')"
  if [ "$w" != "$1" ]; then printf '(^|[^A-Za-z0-9_])%s' "$e"; else printf '(^|[^A-Za-z0-9_])%s($|[^A-Za-z0-9_])' "$e"; fi
}
# find_word <word> <paths...>: file:line:text of every line that names the word.
find_word() {
  local w="$1"; shift
  grep -r -n -E -e "$(word_pattern "$w")" "$@" 2>/dev/null || true
}

# A Swift file's code without its comments and string literals.
code_only() {
  perl -0777 -pe 's{(#+)"(?:.|\n)*?"\1}{""}g; s{"""(?:.|\n)*?"""}{""}g; s{"(?:\\.|[^"\\\n])*"}{""}g; s{/\*(?:.|\n)*?\*/}{}g; s{//[^\n]*}{}g' "$1"
}

# True when the elevation file exists, so the app binary may hold what it uses (an allow-elevation line).
elevation_present() { local f; f="$(entries elevation-file | head -1 | cut -f1)"; [ -n "$f" ] && [ -f "$f" ]; }
# True when an "elevation" entry may be in this binary: the app's, with the elevation file there, and named in
# allow-elevation. Every other elevation entry stays forbidden, and the menu bar part may hold none of them.
elevation_allows() { # elevation_allows <app|agent> <entry>
  [ "$1" = app ] && elevation_present && entries allow-elevation | grep -q -x -F -e "$2"
}

check_icon() { # check_icon <bundle> <who> <px>: Info.plist names an icon, the .icns is there and holds a px image
  local b="$1" who="$2" want="$3" name file px
  name="$(plutil -extract CFBundleIconFile raw -o - "$b/Contents/Info.plist" 2>/dev/null || true)"
  [ -n "$name" ] || { fail "$who icon: Info.plist names none (CFBundleIconFile)"; return; }
  file="$b/Contents/Resources/${name%.icns}.icns"
  [ -f "$file" ] || { fail "$who icon: $name, no such file in Contents/Resources"; return; }
  # The largest image in the file: PNG entries by their header, ic04 is 16 px.
  px="$(/usr/bin/python3 -I -c '
import struct, sys
b = open(sys.argv[1], "rb").read(); i, best = 8, 0
if b[:4] != b"icns": sys.exit(print(0))
while i + 8 <= len(b):
    t, n = b[i:i + 4], struct.unpack(">I", b[i + 4:i + 8])[0]
    d = b[i + 8:i + n]
    if d[:8] == b"\x89PNG\r\n\x1a\n": best = max(best, struct.unpack(">I", d[16:20])[0])
    elif t == b"ic04": best = max(best, 16)
    if n < 8: break
    i += n
print(best)' "$file")"
  if [ "$px" -ge "$want" ]; then pass "$who icon: $(basename "$file"), largest image $px px"
  else fail "$who icon: $(basename "$file") holds no $want px image (largest $px px)"; fi
}

check_bundle() { # check_bundle <app>
  local a="$1" bin info kb bytes execs n priv logins ents keys k pat sym fw s url
  info="$a/Contents/Info.plist"
  bin="$a/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$info")"
  [ -f "$bin" ] || { fail "no executable in $a"; return; }

  kb="$(du -sk "$a" | cut -f1)"
  bytes=$((kb * 1024))
  if [ "$bytes" -le "$(limit app-bytes)" ]; then pass "app on disk: $kb KB ($bytes bytes), limit $(limit app-bytes) bytes"
  else fail "app on disk: $kb KB ($bytes bytes), over $(limit app-bytes) bytes"; fi

  # The menu bar part in Contents/Library/LoginItems is counted on its own (check_agent).
  # Each one must be named by an allow-exec line, by its path inside the bundle.
  execs=0
  n=0
  while IFS= read -r -d '' f; do
    file -b --no-dereference "$f" | head -1 | grep -q 'Mach-O' || continue
    execs=$((execs + 1))
    if ! entries allow-exec | grep -q -x -F -e "${f#"$a/"}"; then fail "executable not named by allow-exec: ${f#"$a/"}"; n=$((n + 1)); fi
  done < <(find "$a" -path "$a/Contents/Library/LoginItems" -prune -o -type f -print0)
  if [ "$execs" -le "$(limit executables)" ]; then
    [ "$n" -gt 0 ] || pass "executables in the bundle: $execs, limit $(limit executables), each named by allow-exec"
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
  if [ -d "$a/Contents/Library/LoginItems" ]; then
    while IFS= read -r -d '' li; do check_agent "$li"; done \
      < <(find "$a/Contents/Library/LoginItems" -mindepth 1 -maxdepth 1 -name '*.app' -print0)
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
  check_icon "$a" app 1024
  check_updater "$a"

  check_binary "$bin" app
}

check_updater() { # check_updater <app>: the embedded frameworks (embed lines) and the updater's settings
  local a="$1" fw name want got part n=0 v k
  while IFS= read -r -d '' fw; do
    name="$(basename "$fw" .framework)"
    want="$(entries embed | awk -F'\t' -v n="$name" '$1 == n { print $2 }')"
    if [ -z "$want" ]; then fail "framework in the app not named by an embed line: $name"; n=$((n + 1)); continue; fi
    got="$(plutil -extract CFBundleShortVersionString raw -o - "$fw/Resources/Info.plist" 2>/dev/null || true)"
    if [ "$got" != "$want" ]; then fail "$name is version ${got:-unknown}, budgets.tsv embeds $want"; n=$((n + 1)); fi
    for part in XPCServices Headers PrivateHeaders Modules; do
      if [ -e "$fw/$part" ] || [ -e "$fw/Versions/Current/$part" ]; then fail "$name is not trimmed: it has $part"; n=$((n + 1)); fi
    done
    if [ -n "$(find "$fw" -type d -name '*.lproj' ! -name Base.lproj ! -name en.lproj | head -1)" ]; then
      fail "$name is not trimmed: it has localisations beyond Base and en"; n=$((n + 1))
    fi
    while IFS= read -r -d '' part; do
      file -b --no-dereference "$part" | head -1 | grep -q 'Mach-O' || continue
      if [ "$(lipo -archs "$part" 2>/dev/null)" != arm64 ]; then
        fail "$name is not trimmed: ${part#"$fw/"} is $(lipo -archs "$part" 2>/dev/null || echo unreadable)"; n=$((n + 1))
      fi
    done < <(find "$fw" -type f -print0)
  done < <(find "$a/Contents/Frameworks" -mindepth 1 -maxdepth 1 -name '*.framework' -print0 2>/dev/null)
  while IFS=$'\t' read -r k v; do
    got="$(plutil -extract "$k" raw -o - "$a/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$got" != "$v" ]; then fail "Info.plist $k is ${got:-missing}, budgets.tsv requires $v"; n=$((n + 1)); fi
  done < <(entries require-plist)
  k="$(plutil -extract SUPublicEDKey raw -o - "$a/Contents/Info.plist" 2>/dev/null || true)"
  if ! printf '%s' "$k" | base64 -D 2>/dev/null | wc -c | grep -q -x ' *32'; then
    fail "Info.plist SUPublicEDKey is not a 32-byte EdDSA public key"; n=$((n + 1))
  fi
  [ "$n" -gt 0 ] || pass "updater: $(entries embed | cut -f1,2 | tr '\t' ' ' | paste -sd, -), trimmed; Info.plist keys as required"
}

allowed_in() { # allowed_in <app|agent> <entry>: true when allow-in lets that binary have the entry
  entries allow-in | awk -F'\t' -v w="$1" -v e="$2" '$1 == w && $2 == e { f = 1 } END { exit !f }'
}

check_binary() { # check_binary <binary> <app|agent>: imports, frameworks, strings, URLs
  local bin="$1" who="$2" n=0 imports libs strs sym fw s url
  imports="$(nm -u "$bin" 2>/dev/null || true)"
  libs="$(otool -L "$bin" | tail -n +2)"
  strs="$(strings -a "$bin")"
  while IFS=$'\t' read -r sym tag; do
    [ "$tag" = elevation ] && elevation_allows "$who" "$sym" && continue
    allowed_in "$who" "$sym" && continue
    if grep -q -x -F -e "$sym" <<< "$imports"; then fail "$who binary imports $sym"; n=$((n + 1)); fi
  done < <(entries forbid-symbol)
  while IFS=$'\t' read -r fw tag; do
    [ "$tag" = elevation ] && elevation_allows "$who" "$fw" && continue
    allowed_in "$who" "$fw" && continue
    if grep -q -F -e "/$fw.framework/" <<< "$libs"; then fail "$who binary links $fw.framework"; n=$((n + 1)); fi
  done < <(entries forbid-framework)
  while IFS=$'\t' read -r s tag; do
    [ "$tag" = elevation ] && elevation_allows "$who" "$s" && continue
    allowed_in "$who" "$s" && continue
    if grep -q -F -e "$s" <<< "$strs"; then fail "$who binary contains the text \"$s\""; n=$((n + 1)); fi
  done < <(entries forbid-string)
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    if ! entries allow-url | grep -q -x -F -e "$url"; then fail "$who binary names a URL not in allow-url: $url"; n=$((n + 1)); fi
  done < <(grep -o -E 'https?://[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "\\)]*' <<< "$strs" | sort -u)
  [ "$n" -gt 0 ] || pass "$who binary: no forbidden import, framework or text; URLs only from allow-url"
}

check_agent() { # check_agent <login item app>: the menu bar part (docs/MENU-BAR.md)
  local g="$1" info bin kb bytes execs n=0 k pat t keys everything
  info="$g/Contents/Info.plist"
  [ -f "$info" ] || { fail "login item $(basename "$g") has no Info.plist"; return; }
  bin="$g/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$info")"
  [ -f "$bin" ] || { fail "no executable in $(basename "$g")"; return; }
  kb="$(du -sk "$g" | cut -f1)"
  bytes=$((kb * 1024))
  if [ "$bytes" -le "$(limit agent-bytes)" ]; then pass "menu bar part on disk: $kb KB ($bytes bytes), limit $(limit agent-bytes) bytes"
  else fail "menu bar part on disk: $kb KB ($bytes bytes), over $(limit agent-bytes) bytes"; fi
  execs=0
  while IFS= read -r -d '' f; do
    file -b --no-dereference "$f" | head -1 | grep -q 'Mach-O' && execs=$((execs + 1))
  done < <(find "$g" -type f -print0)
  if [ "$execs" -le "$(limit agent-executables)" ]; then pass "executables in the menu bar part: $execs, limit $(limit agent-executables)"
  else fail "executables in the menu bar part: $execs, over $(limit agent-executables)"; fi
  # An accessory app: LSUIElement, and no other background or prompt key.
  if [ "$(plutil -extract LSUIElement raw -o - "$info" 2>/dev/null)" = "true" ]; then pass "menu bar part: an accessory app (LSUIElement)"
  else fail "menu bar part: no LSUIElement, so it would show in the Dock"; fi
  keys="$(plutil -convert json -o - "$info" | /usr/bin/python3 -I -c 'import json,sys; print("\n".join(json.load(sys.stdin)))')"
  while IFS=$'\t' read -r pat; do
    [ "$pat" = LSUIElement ] && continue
    while IFS= read -r k; do
      # shellcheck disable=SC2053
      if [[ "$k" == $pat ]]; then fail "menu bar part's Info.plist has $k"; n=$((n + 1)); fi
    done <<< "$keys"
  done < <(entries forbid-plist-key)
  [ "$n" -gt 0 ] || pass "menu bar part's Info.plist: no privileged, prompt or background key"
  # macOS shows the posting app's icon on a notification: the reminder's notifications show this one.
  check_icon "$g" "menu bar part" 128
  check_binary "$bin" agent
  everything="$(nm -a "$bin" 2>/dev/null; otool -L "$bin"; strings -a "$bin")"
  n=0
  while IFS=$'\t' read -r t; do
    if grep -q -F -e "$t" <<< "$everything"; then fail "menu bar part contains $t"; n=$((n + 1)); fi
  done < <(entries forbid-agent)
  [ "$n" -gt 0 ] || pass "menu bar part: AppKit, Foundation and its own module only"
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
  hdiutil create -quiet -volname "oort clean" -srcfolder "$stage" -fs HFS+ -format ULMO \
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

# --- the menu bar part's cost: run on any Mac; a status item and no window --------------------------------------

agent_usage() {
  local a="$1" g bin out1 out2 line
  g="$(find "$a/Contents/Library/LoginItems" -mindepth 1 -maxdepth 1 -name '*.app' 2>/dev/null | head -1)"
  [ -n "$g" ] || { fail "no menu bar part in $a"; return; }
  bin="$g/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$g/Contents/Info.plist")"
  if pgrep -f "$bin" >/dev/null 2>&1; then echo "the menu bar part is already running; quit it first" >&2; exit 2; fi
  out1="$(mktemp "${TMPDIR:-/tmp}/oortclean-agent.XXXXXX")"
  out2="$(mktemp "${TMPDIR:-/tmp}/oortclean-agent.XXXXXX")"
  echo "      measuring the menu bar part for 70 s, menu closed (free space in the bar, and the icon only)"
  "$bin" --measure-usage 60 > "$out1" 2>/dev/null &
  local p1=$!
  "$bin" --measure-usage 60 --icon-only > "$out2" 2>/dev/null &
  local p2=$!
  wait "$p1" "$p2" || true
  for line in "free space in the bar:$out1" "icon only:$out2"; do
    local label="${line%%:*}" f="${line#*:}" r
    r="$(/usr/bin/python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print("%.4f %.3f %.1f" % (d["cpuPercentOfOneCore"], d["wakeupsPerSecond"], d["footprintMB"]))' "$f" 2>/dev/null || true)"
    if [ -z "$r" ]; then fail "menu bar part ($label): no measurement: $(cat "$f")"; continue; fi
    set -- $r
    if awk -v v="$1" -v l="$(limit agent-cpu-millipercent)" 'BEGIN { exit !(v * 1000 <= l) }'; then
      pass "menu bar part CPU ($label): $1 % of one core over 60 s, limit $(awk -v l="$(limit agent-cpu-millipercent)" 'BEGIN { print l / 1000 }') %"
    else fail "menu bar part CPU ($label): $1 % of one core over 60 s, over the limit"; fi
    if awk -v v="$2" -v l="$(limit agent-wakeups-centi)" 'BEGIN { exit !(v * 100 <= l) }'; then
      pass "menu bar part wakeups ($label): $2 per s, limit $(awk -v l="$(limit agent-wakeups-centi)" 'BEGIN { print l / 100 }') per s"
    else fail "menu bar part wakeups ($label): $2 per s, over the limit"; fi
    if awk -v v="$3" -v l="$(limit agent-memory-mb)" 'BEGIN { exit !(v <= l) }'; then
      pass "menu bar part memory ($label): $3 MB after 70 s, limit $(limit agent-memory-mb) MB"
    else fail "menu bar part memory ($label): $3 MB after 70 s, over $(limit agent-memory-mb) MB"; fi
  done
  rm -f "$out1" "$out2"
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
  for planted in daemon login-item two-login-items prompt-key helper-tool agent-dock no-icon agent-no-icon \
                 sparkle-xpc sparkle-lproj other-framework profiling unnamed-exec test-feed; do
    rm -rf "$t/app.app"; ditto "$a" "$t/app.app"
    case "$planted" in
      daemon) mkdir -p "$t/app.app/Contents/Library/LaunchDaemons"
              echo '<plist/>' > "$t/app.app/Contents/Library/LaunchDaemons/com.example.planted.plist"
              expect "a planted launch daemon" "privileged part in the bundle" check_bundle_only "$t/app.app" ;;
      login-item) mkdir -p "$t/app.app/Contents/Library/LoginItems/Planted.app"
              expect "a planted second login item" "over $(limit login-items)" check_bundle_only "$t/app.app" ;;
      no-icon) rm -f "$t/app.app/Contents/Resources/AppIcon.icns"
              expect "an app without its icon file" "app icon: AppIcon, no such file" check_bundle_only "$t/app.app" ;;
      agent-no-icon) local m
              m="$(find "$t/app.app/Contents/Library/LoginItems" -mindepth 1 -maxdepth 1 -name '*.app' | head -1)"
              plutil -remove CFBundleIconFile "$m/Contents/Info.plist"
              expect "a menu bar part whose Info.plist names no icon" "menu bar part icon: Info.plist names none" check_bundle_only "$t/app.app" ;;
      agent-dock) local g
              g="$(find "$t/app.app/Contents/Library/LoginItems" -mindepth 1 -maxdepth 1 -name '*.app' | head -1)"
              plutil -remove LSUIElement "$g/Contents/Info.plist"
              expect "a menu bar part that would show in the Dock" "no LSUIElement" check_bundle_only "$t/app.app" ;;
      two-login-items) mkdir -p "$t/app.app/Contents/Library/LoginItems/A.app" "$t/app.app/Contents/Library/LaunchAgents"
              echo '<plist/>' > "$t/app.app/Contents/Library/LaunchAgents/com.example.planted.plist"
              expect "two planted background items" "over $(limit login-items)" check_bundle_only "$t/app.app" ;;
      prompt-key) plutil -insert NSAppleEventsUsageDescription -string planted "$t/app.app/Contents/Info.plist"
              expect "a planted Automation prompt key" "Info.plist has NSAppleEventsUsageDescription" check_bundle_only "$t/app.app" ;;
      sparkle-xpc) mkdir -p "$t/app.app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc"
              expect "Sparkle with its XPC services" "Sparkle is not trimmed: it has XPCServices" check_bundle_only "$t/app.app" ;;
      sparkle-lproj) mkdir -p "$t/app.app/Contents/Frameworks/Sparkle.framework/Versions/B/Resources/de.lproj"
              expect "Sparkle with another localisation" "Sparkle is not trimmed: it has localisations" check_bundle_only "$t/app.app" ;;
      other-framework) mkdir -p "$t/app.app/Contents/Frameworks/Planted.framework"
              expect "a framework no embed line names" "not named by an embed line: Planted" check_bundle_only "$t/app.app" ;;
      profiling) plutil -replace SUEnableSystemProfiling -bool true "$t/app.app/Contents/Info.plist"
              expect "Sparkle's system profile turned on" "SUEnableSystemProfiling is true, budgets.tsv requires false" check_bundle_only "$t/app.app" ;;
      unnamed-exec) cp /usr/bin/true "$t/app.app/Contents/Resources/planted"
              expect "an executable no allow-exec line names" "executable not named by allow-exec: Contents/Resources/planted" check_bundle_only "$t/app.app" ;;
      test-feed) plutil -insert OortCleanTestFeed -string "http://127.0.0.1/appcast.xml" "$t/app.app/Contents/Info.plist"
              expect "a test build's feed" "Info.plist has OortCleanTestFeed" check_bundle_only "$t/app.app" ;;
      helper-tool) mkdir -p "$t/app.app/Contents/Library/LaunchServices"
              cp /usr/bin/true "$t/app.app/Contents/Library/LaunchServices/com.example.helper"
              expect "a planted privileged helper tool" "privileged part in the bundle" check_bundle_only "$t/app.app"
              expect "an executable over the limit" "executables in the bundle: [0-9]*, over" check_bundle_only "$t/app.app" ;;
    esac
  done
  # Sources: a planted forbidden word and an unlisted URL.
  mkdir -p "$t/src/Sources/X"
  printf 'import ServiceManagement\nlet ok = SMJobBless(nil, nil, nil, nil)\n' > "$t/src/Sources/X/a.swift"
  printf 'let u = URL(string: "https://example.com/track")!\n' > "$t/src/Sources/X/b.swift"
  expect "SMJobBless in a source" 'source names "SMJobBless"' check_sources_only "$t/src"
  expect "an unlisted URL in a source" "URL not in allow-url: https://example.com/track" check_sources_only "$t/src"
  printf 'let s = SMAppService.daemon(plistName: "com.example.planted.plist")\n' > "$t/src/Sources/X/d.swift"
  expect "SMAppService.daemon in a source" 'source names "daemon(plistName"' check_sources_only "$t/src"

  # The elevation file. A copy of the real tree's file passes: the pin matches and its three lines have the fixed shape.
  local elev base
  elev="$(entries elevation-file | cut -f1)"
  base="$t/elev-base"
  mkdir -p "$base/Sources/X" "$(dirname "$base/$elev")"
  cp "$elev" "$base/$elev"
  allowed "the real elevation file, pinned" "sources: no forbidden API, no elevation outside" check_sources_only "$base"
  # plant <name>: a fresh copy of that tree in $t/<name>, for one bypass.
  plant() { rm -rf "$t/$1"; ditto "$base" "$t/$1"; }
  P="Sources/X/Extra.swift"

  # A changed elevation file with its pin unchanged: even a harmless comment fails.
  plant pin; printf '// a harmless line\n' >> "$t/pin/$elev"
  expect "a changed elevation file with an unchanged pin" "changed: its SHA-256 is" check_sources_only "$t/pin"

  # Review: a second root path in another file through the elevation file's own constants, and the admin clause
  # spelled without "with".
  plant p1
  cat > "$t/p1/$P" <<'EOF'
public func extraRoot(runner: CommandRunner) throws -> CommandResult {
    try runner.run(executable: Elevation.tool, arguments: ["-e", #"do shell script "/usr/bin/true" administrator privileges true"#], environment: Elevation.environment)
}
EOF
  expect "the admin clause as 'administrator privileges true' in another file" 'source names "administrator privileges" outside' check_sources_only "$t/p1"
  expect "the elevation file's type named in another folder" 'names "Elevation\*" outside Sources/OortCleanCore/TuneUp/' check_sources_only "$t/p1"
  plant badm
  printf 'let s = #"do shell script "/usr/bin/true" given %sclass badm%s:true"#\n' '«' '»' > "$t/badm/$P"
  expect "the admin clause as its raw code, given class badm" 'source names "badm" outside' check_sources_only "$t/badm"
  plant osa
  printf 'let t = "/usr/bin/osascript"\nlet c = "/usr/bin/osacompile"\n' > "$t/osa/$P"
  expect "osascript in another file" 'source names "osascript" outside' check_sources_only "$t/osa"
  expect "osacompile in another file" 'source names "osacompile" outside' check_sources_only "$t/osa"
  plant nsa
  printf 'let s = NSAppleScript(source: "return 1")\n' > "$t/nsa/$P"
  expect "NSAppleScript in another file" 'source names "NSAppleScript" outside' check_sources_only "$t/nsa"

  # Review: macOS's other ways to the same dialog.
  plant p2
  cat > "$t/p2/$P" <<'EOF'
public func extraRoot2(runner: CommandRunner) throws -> CommandResult {
    try runner.run(executable: "/usr/bin/security", arguments: ["execute-with-privileges", "/bin/sh", "-c", "true"], environment: [:])
}
public func extraRoot3(runner: CommandRunner) throws -> CommandResult {
    try runner.run(executable: "/usr/libexec/authopen", arguments: ["-c", "-w", "/etc/sudoers.d/x"], environment: [:])
}
EOF
  expect "security execute-with-privileges" 'source names "execute-with-privileges" outside' check_sources_only "$t/p2"
  expect "authopen" 'source names "authopen" outside' check_sources_only "$t/p2"
  plant auth
  printf 'var r: AuthorizationRef?\nlet s = AuthorizationCreate(nil, nil, [], &r)\nlet x = AuthorizationExecuteWithPrivileges\n' > "$t/auth/$P"
  expect "the Authorization family in another file" 'source names "Authorization\*" outside' check_sources_only "$t/auth"

  # Review: strings built at run time in another file, and a lookup by name.
  plant p3
  cat > "$t/p3/$P" <<'EOF'
import Foundation
enum Planted {
    static let fn = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "Authorization" + "ExecuteWithPrivileges")
    static let runner = "/usr/bin/" + "osa" + "script"
    static let words = "with admin" + "istrator privileges"
}
EOF
  expect "a dlsym lookup with a name built at run time" 'source names "dlsym"' check_sources_only "$t/p3"
  expect "a part of an Authorization name built at run time" 'source names "Authorization\*" outside' check_sources_only "$t/p3"
  plant dyn
  printf 'let h = dlopen("/x", 0)\nlet c: AnyClass? = NSClassFromString("NS" + "Task")\nlet s = NSSelectorFromString("x")\n' > "$t/dyn/$P"
  expect "dlopen" 'source names "dlopen" outside' check_sources_only "$t/dyn"
  expect "NSClassFromString" 'source names "NSClassFromString" outside' check_sources_only "$t/dyn"
  expect "NSSelectorFromString" 'source names "NSSelectorFromString" outside' check_sources_only "$t/dyn"
  plant sudo
  printf 'let s = "/usr/bin/sudo"\n' > "$t/sudo/$P"
  expect "sudo in another file" 'source names "sudo" outside' check_sources_only "$t/sudo"

  # Review: a value joined into a root line with a raw string's interpolation.
  plant p4
  cat >> "$t/p4/$elev" <<'EOF'
extension Elevation {
    static func joined(_ path: String) -> String { #"do shell script "/usr/bin/env -i /bin/rm -rf \#(path)" with administrator privileges"# }
}
EOF
  expect "a raw string's interpolation in the elevation file" "has a backslash" check_sources_only "$t/p4"
  expect "a fourth script line" "holds 4 script lines" check_sources_only "$t/p4"
  plant interp
  printf 'func run(_ p: String) -> String { "do shell script \\"rm -rf \\(p)\\" with administrator privileges" }\n' >> "$t/interp/$elev"
  expect "a plain interpolation in the elevation file" "has a backslash" check_sources_only "$t/interp"

  # Review: a lasting root part with no word the old list named: a setuid copy and a login hook.
  plant p5
  cat >> "$t/p5/$elev" <<'EOF'
extension Elevation {
    private static let keepScript = #"do shell script "/usr/bin/env -i /usr/bin/install -o root -m 4755 /Users/Shared/t /usr/local/bin/t && /usr/bin/env -i /usr/bin/defaults write /Library/Preferences/com.apple.loginwindow LoginHook /Users/Shared/h" with prompt "x" with administrator privileges"#
}
EOF
  expect "a setuid install in the elevation file" 'names "install"' check_sources_only "$t/p5"
  expect "a login hook in the elevation file" 'names "LoginHook"' check_sources_only "$t/p5"
  expect "defaults write in the elevation file" 'names "defaults"' check_sources_only "$t/p5"
  expect "a fourth line of the fixed shape" "holds 4 script lines, 4 of them" check_sources_only "$t/p5"

  # Review: in the elevation file, launchd parts built at run time.
  plant built
  cat >> "$t/built/$elev" <<'EOF'
extension Elevation {
    static let dir = "/Library/Launch" + "Daemons"
    static let tool = "/bin/launch" + "ctl"
    static let args = ["boot" + "strap", "system", dir + "/x.plist"].joined(separator: " ")
}
EOF
  expect "a string joined with + in the elevation file" 'code has "+"' check_sources_only "$t/built"
  expect "a string joined with joined in the elevation file" 'code has "joined"' check_sources_only "$t/built"
  plant daemon
  printf 'let load = #"do shell script "/bin/launchctl bootstrap system /Library/LaunchDaemons/x.plist" with administrator privileges"#\n' >> "$t/daemon/$elev"
  expect "a launch daemon put in place by the elevation file" 'names "/Library/LaunchDaemons"' check_sources_only "$t/daemon"
  expect "launchctl in the elevation file" 'names "launchctl"' check_sources_only "$t/daemon"
  plant value
  printf 'let e = ProcessInfo.processInfo.environment\nlet r = CommandLine.arguments\n' >> "$t/value/$elev"
  expect "a value read from outside in the elevation file" 'code has "Process"' check_sources_only "$t/value"
  expect "the arguments read in the elevation file" 'code has "CommandLine"' check_sources_only "$t/value"
  # A + or a word in a comment or a literal is not code.
  plant lit
  printf '// a + b, joined\n' >> "$t/lit/$elev"
  expect "a comment line, which still changes the pin" "changed: its SHA-256 is" check_sources_only "$t/lit"
  if check_sources_only "$t/lit" 2>&1 | grep -q 'code has'; then
    echo "FAIL  self-test: a + in a comment of the elevation file is read as code"; selftest_fails=$((selftest_fails + 1))
  else echo "ok    self-test: a + in a comment of the elevation file is not read as code"; fi

  # The binary (a plain file stands in for it, so strings reads all of it): with the elevation file there, the app
  # may hold only what allow-elevation names; the menu bar part none of it.
  printf '\0do shell script\0with administrator privileges\0' > "$t/bin-ok"
  allowed "the elevation file's texts in the app binary" "app binary: no forbidden" check_binary_only "$t/bin-ok" app
  expect "the elevation file's texts in the menu bar part's binary" 'agent binary contains the text "do shell script"' check_binary_only "$t/bin-ok" agent
  local s
  for s in osascript /usr/bin/sudo execute-with-privileges authopen security_authtrampoline osacompile LoginHook; do
    printf '\0%s\0' "$s" > "$t/bin-x"
    expect "\"$s\" in the app binary beside the elevation file" "app binary contains the text \"$s\"" check_binary_only "$t/bin-x" app
  done

  # A DMG over the limit.
  mkfile -n "$(( $(limit dmg-bytes) + 1 ))" "$t/big.dmg"
  expect "a DMG over the limit" "over $(limit dmg-bytes)" check_dmg_only "$t/big.dmg"
  [ "$selftest_fails" = 0 ] && echo "Self-test: every planted part was caught." || { echo "Self-test: $selftest_fails not caught."; exit 1; }
}
check_bundle_only() { fails=0; check_bundle "$1"; }
check_sources_only() { fails=0; check_sources "$1"; }
check_binary_only() { fails=0; check_binary "$1" "$2"; }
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
  agent) agent_usage "$app" ;;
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

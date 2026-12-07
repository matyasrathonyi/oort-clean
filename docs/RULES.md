# Rules and the deny list

Written 2026-12-04. The rules say what oort clean may remove. The deny list says what it never removes. The app rules
say what belongs to an app, and how that is proved. All three are data, in `Sources/OortCleanCore/Resources/`,
versioned with the code and tested. This file describes their format.

## Loading fails closed

`RuleLoader`, `AppRuleLoader` and `DenyList.load` refuse a file that does not parse, has an unknown key, has a schema version other
than 1, or breaks a check below. They throw, and a caller with no rule set or no deny list has nothing to remove
with: the removal engine needs a loaded `DenyList` value, and the only way to get one is a load that passed.

## `rules.json`

Top level: `schemaVersion` (1), `rulesVersion` (a date and a number, changed with every edit), `rules`.

Each rule:

| Field | Meaning |
|---|---|
| `id` | Lowercase words joined by hyphens. Unique. |
| `group`, `title` | How the Junk tab groups and names it. |
| `what` | What the items are. |
| `whyItRebuilds` | Why they come back by themselves, or that they do not. |
| `mustBeClosed` | Apps and tools that must not run: `name`, `bundleIds`, `processNames`. |
| `ownerFromFolderName` | Each item's folder name is its owner's bundle id, and that app must be closed. A name that is not a bundle id is listed and never ticked. |
| `tickedByDefault` | True only for what rebuilds by itself (SPEC section 2). |
| `minAgeDays` | Items changed more recently are not removable. 0 means no limit. |
| `keepNewest` | The newest N items are kept. |
| `requireGitIgnored` | Project folders only: git must ignore the folder. Asked of the developer tools' git, never the `/usr/bin` shim, with every program a repository or a configuration could name switched off (`core.fsmonitor`, hooks, pager, ssh command, credential helpers), no system or global configuration, no inherited environment and a 10 second limit. An error, a timeout, a repository git refuses (another owner, `safe.directory` is not widened) or missing developer tools: not ignored, so not offered (`GitIgnoreCheck` in `Support/CommandRunner.swift`, SPEC section 3 rule 3). |
| `target` | Where the items are. See below. |
| `action` | `moveToHolding`, or `ownerCommand` with `executableCandidates` (absolute paths, first found is used) and fixed `arguments`. |
| `evidence` | Optional, required for rules added from 2026-12-05: the tool's own documentation or source, each as `https://... (read YYYY-MM-DD)`. Any other form does not load. |
| `afterwards` | Optional, required for rules added from 2026-12-05: what the person waits for after a clean (a download, a rebuild, nothing). Shown in Junk's group as `afterwards`. |
| `ownData` | Optional. True for the person's own data that does not come back (browser history). Such a rule cannot be ticked by default (a rule with both does not load), Settings cannot tick it by default, and a clean that takes any of it shows its exact list first, with "This cannot be undone." unless removed things are kept (SPEC section 3, rule 8). Added 2026-12-05. |

Targets. Every path is relative to the home folder, with no leading slash, no `.` or `..`, and never inside
`Library/Mobile Documents` or `Library/CloudStorage`.

| `kind` | Items |
|---|---|
| `childrenOf` | Each direct child of `base`. |
| `filesIn` | Each regular file directly in `base` whose extension is in `extensions`. |
| `projectArtifacts` | Folders named in `artifacts` under `searchRoots`, at most `maxDepth` deep, each with one of its `markers` next to it. Age is the newest of the folder, its parent and the marker. |
| `foldersMatching` | Folders under `base` that one of `patterns` names, each folder whole one item. A pattern is relative to `base`; each of its parts may use `fnmatch(3)` wildcards, except the last, which must be a plain name, so `*/Cache` takes every profile's `Cache` folder and never a profile. A wildcard never spans a slash and never matches a name starting with a dot. Only real folders on the base's volume are entered or taken, never a link. `moveToHolding` only. Added 2026-12-05 for browser caches. |
| `filesMatching` | Regular files under `base` that one of `patterns` names, each file one item, with the pattern form of `foldersMatching` (the last part a plain name). Every part on the way is a real folder on the base's volume; the last part takes only a regular file, never a folder or a link. `moveToHolding` only. A file named `<name>-journal` goes only once its database `<name>` is gone, and a database goes only with its journal when the journal holds anything (`journalWithoutDatabase`, `journalLeftBehind`). Added 2026-12-05 for browser history. |
| `chosenFiles` | Regular files inside the folders of the person's own files that the Overview reads. Names no folder and takes no other target field; never ticked by default; `moveToHolding` only. Only the own-files engine accepts it, and Junk never lists it. |
| `none` | No paths. For `ownerCommand` rules. `sizeFrom` names folders whose size is shown; the rule is listed only when one exists. |

A rule with `ownerCommand` has no path target, and a rule with `moveToHolding` has no command. The removal engine
runs a command only if the plan's executable is one of the rule's candidates and its arguments equal the rule's.

One folder, one rule. A folder that a rule names (`base` or `sizeFrom`) is never an item of another rule: Junk does
not list it under the other rule (so App caches does not list `Library/Caches/JetBrains`, for example), and the
engine refuses it, or a folder that holds it, under any rule but its own (`otherRule`). So a folder is counted once
and removed only on its own rule's terms.

## Developer and downloaded-tool rules (added 2026-12-05)

Each was checked against the tool's own documentation or source; the pages are in each rule's `evidence`. Ticked by
default only when it rebuilds by itself, offline or cheaply, and nothing a person made can be inside.

| Rule | Folder (home) | How | Ticked | Must be closed | Afterwards |
|---|---|---|---|---|---|
| `pip-cache` | `Library/Caches/pip` | `pip3 cache purge` | no | pip | next install downloads again |
| `pnpm-store-prune` | `Library/pnpm/store`, `Library/Caches/pnpm` | `pnpm store prune` (unused packages only) | yes | pnpm | nothing, unless a removed package is needed again |
| `go-module-cache` | `go/pkg/mod` | `go clean -modcache` | no | go | next build downloads modules; offline fails |
| `cocoapods-cache` | `Library/Caches/CocoaPods` | `pod cache clean --all` | no | pod | next pod install downloads again |
| `cargo-registry-src` | `.cargo/registry/src` | move to holding | yes | cargo, rustc | Cargo unpacks again from its archives, offline |
| `cargo-git-checkouts` | `.cargo/git/checkouts` | move to holding | yes | cargo, rustc | Cargo checks out again from its bare clones, offline |
| `cargo-registry-cache` | `.cargo/registry/cache` | move to holding | no | cargo, rustc | next build downloads crates; offline fails |
| `jetbrains-caches` | `Library/Caches/JetBrains` | move to holding | no (Local History is here) | an item open in a running IDE is not removed | re-index, can take minutes |
| `jetbrains-logs` | `Library/Logs/JetBrains` | move to holding | yes | an item open in a running IDE is not removed | nothing |
| `vscode-code-cache` | `Library/Application Support/Code/Code Cache` | move to holding | yes | VS Code | one slower start |
| `vscode-logs` | `Library/Application Support/Code/logs` | move to holding | yes | VS Code | nothing |
| `simulator-dyld-cache` | `Library/Developer/CoreSimulator/Caches/dyld` | move to holding | no (Apple does not document it) | Simulator, Xcode | slower first start per runtime |
| `playwright-browsers` | `Library/Caches/ms-playwright` | move to holding | no | an item open in a running test is not removed | tests fail until `npx playwright install` |
| `puppeteer-browsers` | `.cache/puppeteer` | move to holding | no | as above | scripts fail until the browser is downloaded again |
| `huggingface-hub` | `.cache/huggingface/hub` | move to holding | never: a person chose these downloads ("can go, your choice") | an item open in a running program is not removed | the next use downloads the model again, often several GB |

JetBrains IDEs, Playwright, Puppeteer and the Hugging Face cache name no app or process: their items are blocked by
the open-file check, not by a process name. A project's `node_modules` is matched only by the existing
`project-artifacts` rule (unticked, 30 days, ignored by git); no cache rule matches it.

Checked and left out:

| Candidate | Why left out |
|---|---|
| Yarn classic cache | Its documentation gives no macOS path. |
| Yarn Berry global cache | The documentation shows `~/.yarn/berry` as a value, not as the default; projects using Plug'n'Play read from it. |
| bun cache | `bun pm cache rm` also deletes the global store projects with `globalStore` depend on, and the official install puts `bun` in a home folder a rule cannot name. |
| Poetry cache | Project virtual environments live in the same folder by default, and its clean command needs a repository name. |
| uv, whole cache | Its documentation says it is never safe to change the cache by hand; the existing `uv cache prune` rule stays. |
| Gradle caches | Gradle cleans them itself; its documentation does not say deleting them by hand is safe. |
| Maven `.m2/repository` | Holds what `mvn install` put there, which may exist nowhere else. Denied. |
| Carthage, SwiftPM caches | Only their source names the folders; App caches already lists them by their bundle-like names. |
| Xcode watchOS, tvOS, visionOS device support | No Apple page found that names or describes them. |
| Docker and container images | In `Library/Containers` (denied), large, not rebuildable offline. |
| Ollama models | Models a person chose, with no folder per model. `.ollama` stays denied. |
| Hugging Face `xet` folder | Holds upload staging a person may resume. |
| Electron apps' `Cache`, `Code Cache`, `GPUCache` in general | Electron's documentation does not name these folders, and the same place holds cookies and local storage. |
| Cursor, Windsurf, Continue, Zed caches | Their documentation names no cache folder (Cursor's pages could not be reached). |
| Claude Code, Codex, Gemini CLI, Copilot CLI logs | They sit inside folders that hold sessions, memories and credentials, which are denied whole; Claude Code sweeps its own after 30 days. |

Denied from 2026-12-05 (`deny-list.json`): every `.claude*` folder and file, `.cursor`, `.gemini`, `.grok`,
`.copilot`, `.continue`, `.codeium`, `Library/Application Support/Claude`, `Library/Application Support/Cursor`, VS
Code's `User` and `Backups`, JetBrains settings, `.cargo/bin`, Cargo's credentials and settings, `go/bin`, `.m2`,
Gradle's `init.d` and `gradle.properties`, `.cocoapods`. `Library/Caches/ms-playwright` left the deny list: it is
the `playwright-browsers` rule now, never ticked.

## Browser caches (added 2026-12-05)

The owner's rule: a clean must never sign anyone out of a site. So only each browser's HTTP cache and compiled code
cache are cleaned, for every profile, and only while that browser is closed: with it open, the row says "Quit Chrome
to clean this" and cannot be ticked. Nothing that keeps a person signed in or holds their data is touched: cookies,
Local Storage, IndexedDB, Session Storage, Service Worker registrations and Cache Storage (sites keep offline data
there, so they count as site data), File System, session and tab state, history and the downloads list, autofill,
saved passwords and `Login Data`, extensions and their data, bookmarks, `Preferences`. Those places are on the deny
list (below). When it was unclear whether a folder holds sign-in state, it was denied. `BrowserCachesTests` builds
each browser's whole profile in a temporary home, cleans the whole of Junk's ticked list there and finds only the
cache folders gone; it also plans each kept file, and each folder above it, directly and finds the engine refuses
every one. One Junk group per browser, ticked by default. Afterwards: pages load a little slower the first time;
nobody is signed out. History is its own group, unticked (below).

| Rule | Folders (home) | Must be closed | Evidence |
|---|---|---|---|
| `chrome-cache` | `Library/Caches/Google/Chrome/*/Cache`, `*/Code Cache` | `com.google.Chrome` | Chromium's `user_data_dir.md` (on a Mac the cache folder is `Library/Caches` plus the profile's path under `Application Support`), `chrome_constants.h` (`Cache`), `storage_partition_impl.cc` (`Code Cache`) |
| `edge-cache` | `Library/Caches/Microsoft Edge/*/Cache`, `*/Code Cache` | `com.microsoft.edgemac` | Microsoft's page naming `~/Library/Application Support/Microsoft Edge`, then Chromium's source |
| `brave-cache` | `Library/Caches/BraveSoftware/Brave-Browser/*/Cache`, `*/Code Cache` | `com.brave.Browser` | brave-core's `build/config.gni` (`BraveSoftware/Brave-Browser`), then Chromium's source |
| `vivaldi-cache` | `Library/Caches/Vivaldi/*/Cache`, `*/Code Cache` | `com.vivaldi.Vivaldi` | Vivaldi's help page naming `Library/Application Support/Vivaldi/Default`, then Chromium's source |
| `arc-cache` | `Library/Caches/Arc/User Data/*/Cache`, `*/Code Cache` | `company.thebrowser.Browser` | Chromium's source, and the guest below |
| `opera-cache` | `Library/Caches/com.operasoftware.Opera/*/Cache`, `*/Code Cache` | `com.operasoftware.Opera` | Chromium's source, and the guest below |
| `firefox-cache` | `Library/Caches/Firefox/Profiles/*/cache2`, `*/startupCache` | `org.mozilla.firefox` | Mozilla's profile documentation (the local folder holds "caches that can safely be deleted"), `CacheFileIOManager.cpp` (`cache2`), `StartupCache.cpp` |
| `zen-cache` | `Library/Caches/zen/Profiles/*/cache2`, `*/startupCache` | `app.zen-browser.zen` | Zen is built on Firefox: Mozilla's sources as above, and the guest below |
| `orion-cache` | `Library/Caches/com.kagi.kagimacOS/WebKit/NetworkCache` | `com.kagi.kagimacOS` | Kagi's technical page (the app cache is `~/Library/Caches/com.kagi.kagimacOS`), WebKit's `WebsiteDataStoreCocoa.mm` (`NetworkCache`; `CacheStorage` beside it stays) |
| `safari-cache` | `Library/Caches/com.apple.Safari/WebKitCache` | `com.apple.Safari` | WebKit's `WebsiteDataStoreCocoa.mm` (the network cache), and the guest below. Listed only with Full Disk Access |

Seen in a macOS 27.2 test guest on 2026-12-05, each browser opened on a test page and quit: Chrome 158.0.8127.108,
Edge 158.0.4370.61, Brave 158.1.100.62, Vivaldi 8.3.4191.52, Arc 1.176.1, Opera 141.0.6089.55, Firefox 161.0.1,
Zen 1.25.1b, Orion 1.1.4 and Safari each made the folders above. Beside them, and not cleaned: `Storage/ext`
(extensions, denied) of Chrome, Edge and Vivaldi, Opera's `System Cache`, Arc's `EaselImagesCache`, Orion's `HSTS`,
`AlternativeServices`, `CacheStorage` and `fsCachedData`, and Firefox's and Zen's `safebrowsing`, `settings`,
`thumbnails` and `remote-settings`. The bundle ids were read from each app's `Info.plist`; the names a running check
looks for are each app's `CFBundleExecutable`.

The real clean in that guest (the release build, every browser closed, Junk's default ticks): every folder above was
gone afterwards and the folders beside them were still there; each browser's cookie and site storage files were
untouched. Relaunched, Chrome and Firefox opened the test site still signed in: the persistent cookie, the Local
Storage value and the IndexedDB value all came back. Brave and Zen too. Opera's cookie was still in its database.
Edge, Vivaldi and Arc had not reached the test site before the clean (their first-run screens), so their sign-in
was not tested. With Chrome open, each Chrome row said "Quit Chrome to clean this" and could not be ticked.

Safari: `Library/Caches/com.apple.Safari` cannot be read without Full Disk Access, and reading it raised no prompt in
the guest. Without access the rule finds nothing and reports nothing, so Junk shows no Safari group and nothing asks
for access (seen in the guest above: no Safari group, no new prompt). With access, not tested.
`Library/Caches/com.apple.*` stays denied; its entry has one exception, Safari's `WebKitCache` (below).

Left out:

| What | Why |
|---|---|
| GPU and shader caches of every browser | They live in the profile folder in `Library/Application Support`, beside cookies and site data, which is denied whole. |
| Opera's `System Cache` | Not documented; left until a source names what it holds. |
| Beta, Dev, Nightly and Canary channels | Their folder names differ; not looked at. |

Denied from 2026-12-05 (`deny-list.json`): the data folders of Chrome, Edge, Brave, Vivaldi, Arc, Opera
(`Library/Application Support/com.operasoftware.Opera`), Firefox, Zen and Orion in `Library/Application Support`,
`Library/Safari`, `Library/Cookies/Cookies.binarycookies`, Orion's `Library/HTTPStorages` and `Library/WebKit`
entries, Orion's `WebKit/CacheStorage`, and each Chromium browser's `*/Storage` in its cache folder (extensions'
data). `Library/Caches/Google` left the deny list: `chrome-cache` names its cache folders, and a folder one rule
names is no other rule's, so App caches no longer lists `Google`, `Firefox`, `Microsoft Edge`, `BraveSoftware`,
`Vivaldi`, `Arc`, `zen`, `com.operasoftware.Opera` or Orion's folder.

## Browser history (added 2026-12-05)

The owner's rule still holds: a clean never signs anyone out and never touches bookmarks, passwords, cookies, site
storage, sessions or extensions. History is the person's own data, so it is its own Junk group, "Browser history",
never ticked by default and never part of the one-press Clean unless the person ticked it in Review; then the clean
shows its exact list first, with "This cannot be undone." (or, with "Keep removed things for 7 days" on, that it can
be put back). Ticking a profile's `History` ticks its journal with it. Each rule acts only while its browser is closed.

| Rule | Files (home) | Must be closed |
|---|---|---|
| `chrome-history` | `Library/Application Support/Google/Chrome/` + `Default/History`, `Default/History-journal`, `Profile */History`, `Profile */History-journal` | `com.google.Chrome` |
| `edge-history` | the same under `Library/Application Support/Microsoft Edge` | `com.microsoft.edgemac` |
| `brave-history` | the same under `Library/Application Support/BraveSoftware/Brave-Browser` | `com.brave.Browser` |
| `vivaldi-history` | the same under `Library/Application Support/Vivaldi` | `com.vivaldi.Vivaldi` |
| `arc-history` | the same under `Library/Application Support/Arc/User Data` | `company.thebrowser.Browser` |

Evidence: Chromium's `history_constants.cc` (`kHistoryFilename` is `History`), `chrome_constants.h` (the first profile
is `Default`, the others `Profile ` and a number), `user_data_dir.md`, and SQLite's "How To Corrupt" page (a journal
must stay with its database, so the engine moves them together).

Seen in a macOS 27.2 test guest on 2026-12-05 (Chrome 158.0.8127.108, Edge, Brave, Vivaldi and Arc, each opened on a
test page and quit): each keeps `History` and `History-journal` in `Default` under the folder above. Chrome's
`History` holds the visited pages, the downloads list (`downloads`) and the visited-link table (`visited_links`), so
no `Visited Links` file exists beside it; no `History Provider Cache` file was there either. After a clean quit the
journal was empty (0 bytes), so it frees nothing and stays; a journal that holds data goes only with its database.

History and its journal are one unit when they are removed and when they are put back (2026-12-05, from a re-check
that showed with real SQLite that an old journal put beside a new History is rolled into it). Put back takes both or
neither, also when only one of them is asked for, and never puts a journal back while a database is at its place:
when the browser has made a new History since, both stay held and the app says "The browser history stays in Recently
removed, because the browser has made a new one since." When History moved but its journal could not be taken (it
changed, or is in use) and is still there, History goes back beside it, so neither is removed. One half state is
left: History held and its journal gone from the clean, when History cannot go back because a new one has its name;
SQLite then deletes the old journal next to the new, empty database instead of applying it (seen in the same
re-check).

macOS guards some of these folders. In the guest, Chrome's, Edge's and Brave's data folders carried macOS's
`com.apple.macl` mark and oort clean, without Full Disk Access, could not list them: their history groups found
nothing and showed nothing, with no prompt and no notice (the guest's notification list held none for oort clean).
Vivaldi's and Arc's folders had no such mark and were listed. So Chrome, Edge and Brave history show only with Full
Disk Access, like Safari's cache.

The real clean in that guest (the release build, no Full Disk Access, Vivaldi closed after it visited a test site
that set a persistent cookie and a Local Storage value, and after a page was bookmarked): with "Vivaldi history"
ticked in Review, the Clean button showed the list first, "Your browser history in Vivaldi is deleted for good. This
cannot be undone.", and `History` was still there; the second press removed it. The empty `History-journal`,
`Bookmarks`, `Cookies`, `Login Data`, `Preferences`, `Top Sites`, `Favicons` and `Sessions` stayed, and so did
Chrome's history (not ticked). Relaunched, Vivaldi opened the test site signed in with its Local Storage value, showed
no message about a damaged profile, and after it quit its new `History` held only the page opened after the clean,
passed SQLite's integrity check, and the bookmark and the cookie were there. Chrome's history was not cleaned there:
granting Full Disk Access needs the administrator's password in System Settings, which the guest's driver does not
type.

What was looked at and left out:

| File | Why it stays |
|---|---|
| `Top Sites` | Holds the most visited sites, taken from History. In the guest, Chrome started with `History` gone and emptied `Top Sites` of the visited test page by itself, so it is not needed. |
| `Favicons` | Bookmarks use the same icons. |
| `Shortcuts`, `Network Action Predictor` | What was typed in the address bar. Not only history; left until a source says what each holds. |
| `Sessions`, `Current Session` | Open tabs: a person would lose them. On the deny list. |
| `Web Data`, `Login Data`, `Cookies`, `Bookmarks`, `Preferences` | Autofill, passwords, sign-ins, bookmarks, settings. Never. |
| Opera's history | Opera's installer could not be completed in the guest, so where Opera keeps its profile was not seen. Left out (not confirmed). |

Safari, Firefox and Zen: no removal. Safari's history is in `Library/Safari`, which macOS guards; Firefox and Zen keep
history and bookmarks in one file, `places.sqlite`. Junk's Review shows, in the "Browser history" section, one
sentence and one row per one of them that is installed, with a quiet button that opens that browser, where the
person clears history from its History menu.

How the deny list lets it through: each Chromium browser's data entry carries `exceptFiles` naming the rule and the
exact files above. Nothing else of the entry changes: the profile folders, every other file in them, a folder or a
link named `History`, and the same files asked for by any other rule (the cache rule, App caches) or by the Files or
Apps engine stay denied. `BrowserHistoryTests` builds each browser's profile in a temporary home, cleans the whole
history group there, and finds only `History` and its journal gone; it also plans every other file of the profile,
and each folder above it, under the history rule, and the engine refuses every one. `BrowserCachesTests` still
cleans Junk's ticked list with history present and finds it untouched.

## `deny-list.json`

Top level: `schemaVersion` (1), `listVersion`, `entries`. Each entry has `pattern`, `scope` (`home`: relative to the
home folder; `absolute`: starts with `/`) and `reason`. Each part of a pattern may use `fnmatch(3)` wildcards.

An entry may also have `ownFiles: true`: a plain folder of the home folder (one part, no wildcard, not a cloud
folder) that holds a person's own files. For the own-files engine only, such an entry does not deny a file inside
it; it still denies the folder itself and everything above it. Every other engine is denied there as before.

An entry may also have `apps: true`. Only `/Applications`, `Library/Containers` and `Library/Group Containers` may
carry it; any other entry with it does not load. For the Apps tab's engine only, such an entry does not deny an item
inside it; it still denies the folder itself and everything above it. Every other engine is denied there as before.

An entry with `home` scope may also have `except`: plain paths (no wildcard), relative to the home folder, each
strictly inside the pattern. A path that is one of them or lies inside one is not denied by that entry; the entry
still denies everything else it covers and every folder above the exception. Only one is used:
`Library/Caches/com.apple.Safari/WebKitCache` on `Library/Caches/com.apple.*`, for `safari-cache` (added 2026-12-05).

An entry with `home` scope and a pattern without wildcards may also have `exceptFiles`: a list of `{ "rule", "paths" }`.
Each path is relative to the home folder, strictly inside the pattern, its last part a plain name; the parts between
may use wildcards (`Profile */History`). It lets through only a regular file at exactly such a path (not a folder,
not a link, nothing inside it), and only when Junk's matcher or engine asks for that one rule. Every other rule, the
Files and Apps engines and every other caller are denied as before. Added 2026-12-05 for browser history (above).

A path is denied when it equals an entry, lies inside one, or holds one. So the home folder itself, and every folder
above a denied place, is denied too. The list must hold `Library/Mobile Documents` and `Library/CloudStorage`, or it
does not load.

## `app-rules.json`

The Apps tab's rules. What belongs to an app is decided by evidence, never by a name alone.

Top level: `schemaVersion` (1), `rulesVersion`, `appFolders`, `neverOfferedPrefixes`, `neverLeftoverSuffixes`,
`places`, `backgroundLeaveAlone`.

| Field | Meaning |
|---|---|
| `appFolders` | Where removable apps are. Only `/Applications` (`absolute`) and `Applications` in the home folder (`home`) load. Apps directly in them, or one level down inside a plain folder, are listed. |
| `neverOfferedPrefixes` | Identifiers never offered, as an app or as a leftover. Must hold `com.apple.`; it also holds `group.com.apple.` and oort clean's own. Any identifier containing `com.apple.` is never offered either. |
| `neverLeftoverSuffixes` | Identifiers never listed as leftovers: apps another store manages (`-setapp`, `.setapp`). |
| `places` | Where an app's parts may be, each with the evidence that proves a part is the app's. |

Each place:

| Field | Meaning |
|---|---|
| `id` | Starts with `app-`. Junk's rule ids never do, so a held clean's tab is known by its ids. |
| `title`, `because` | What the person reads: the part's name and, in a few words, why it belongs. |
| `base` | Relative to the home folder, always inside `Library`, never a dot-folder, a cloud folder, `Library/Keychains`, `Library/Mail`, `Library/Messages` or the phone backups. Only the app bundle's place has none. |
| `evidence` | See below. |
| `suffixes` | `identifierName` only: the part's name is the identifier followed by exactly one of these. |
| `needsFullDiskAccess` | macOS 27 lets an app open other apps' containers only with Full Disk Access. Without it the place is not opened and the tab says so. Container places must say true. |
| `tickable` | A part found here may be ticked when it belongs to this app alone. |
| `forLeftovers` | Looked at when finding what removed apps left. |

Evidence, strongest first:

| `evidence` | Proof |
|---|---|
| `appBundle` | The app itself, in an app folder. Its `Info.plist` names its identifier; the engine reads it again before the move. |
| `containerMetadata` | A container whose own record (`.com.apple.containermanagerd.metadata.plist`, key `MCMMetadataIdentifier`) names the app or a bundle inside it. The folder's name does not count. |
| `groupEntitlement` | A group container named by an application group in the code signature of the app or a bundle inside it. If another installed app declares the same group, it is never ticked and says who else uses it. |
| `identifierName` | A file or folder named exactly with the app's identifier (or a bundle inside it), plus one of the place's suffixes. |
| `identifierByHost` | `<identifier>.<this Mac's id>.plist` in `Preferences/ByHost`. |
| `launchAgentNamesApp` | A launch agent plist whose `Label` or `AssociatedBundleIdentifiers` names the app, or whose program lies inside the app. |
| `launchAgentProgramGone` | A plist in `Library/LaunchAgents` whose program path is gone and which no installed app names (a removed app's agent). At removal the engine reads it again: its label must be the one shown and its program still gone. Only that base is allowed. The app stops the agent before the move. |
| `nameHint` | A folder whose name is the app's name. Only a hint: shown as "may belong to this app, look before you remove it", never ticked, never a leftover, and the engine refuses it. The file does not load if such a place is tickable. |

Whatever a rule says, the Apps tab never offers anything in Documents, Desktop, Downloads, Movies, Music, Pictures,
Public, a cloud folder or a dot-folder of the home folder (`AppsReader.outsideOfferedPlaces`), and its engine refuses
them again at removal.

### Background items left alone

`backgroundLeaveAlone` is the list of background items oort clean never offers to turn off or remove (SPEC section
2, Apps, added 2026-12-05). Each group has a `kind` (`apple`, `security`, `network` or `management`), the `why` a
person reads, `prefixes` (bundle identifiers, lowercase, two parts or more, without a trailing dot: `com.vendor`
matches `com.vendor` and `com.vendor.anything`), and optionally `programNames` (a program's exact file name, for a
VPN or agent installed by a package manager under the package manager's label). An item is matched on its label, its
`AssociatedBundleIdentifiers`, and the identifiers of the app it belongs to. The `apple` group must hold `com.apple`.
A list that does not parse, has an unknown key, an unknown kind or a bad prefix makes the whole file fail to load.
A file without the list loads, and then every background item is left alone.

The vendors' prefixes were written from what the vendors are known to use and were not read from their installed
items here; a missing prefix leaves an item offered only where nothing else stops it, and anything in `/Library` (it needs an administrator), an
app with a system extension and Apple-signed programs are left alone anyway.

### What is offered, in plain words

- An app is offered when it is in an app folder, not Apple's, not oort clean itself, not running, has no system
  extension, and this user may move it. Otherwise it is shown with the reason and nothing is ticked.
- What belongs to it is ticked when the evidence above ties it to this app alone.
- A part shared with another installed app is shown, unticked, with that app's name.
- A folder that only has the app's name is shown, unticked, with "Show in Finder".

### Leftovers of removed apps

Support files are listed as a removed app's only when all of these hold, so a helper, a command-line tool, an app of
another store or an app installed elsewhere is not listed:

1. The name is a bundle identifier of three parts or more, not Apple's, not another store's.
2. No installed app, no bundle inside one, and no running process has that identifier.
3. No installed or running app shares its first two parts (`com.vendor`), and none is a prefix or an extension of it.
4. Launch Services knows no copy of it outside a Trash.
5. It was an app with windows: macOS saved its windows, made it a container, or its settings hold window positions.

Leftovers are never ticked by default. Their parts are found in the places marked `forLeftovers`, by the same exact
names and container records.

## `maintenance.json`

Added 2026-12-05. Tune up's words (SPEC section 2, Overview): one entry per task, by `id`. The keys are `id`,
`title`, `sentence`, `button` and, for a task that runs, `done` (what its tile says after a clean run). Nothing else:
the file names no command, tool, argument, path or kind. What a task runs and whether it asks for an administrator
come from code, the closed enum `TuneUpTask` (`Sources/OortCleanCore/TuneUp/TuneUp.swift`) and, for the three
administrator tasks, `Elevation.swift`. `MaintenanceLoader` refuses the whole file, and Tune up then offers nothing,
when it does not parse, has another schema version or an unknown key, names an unknown task, leaves a task out or
names one twice, has an empty text or a line break, says "optimise", "boost", "speed up" or another speed word, or
when a button's ellipsis does not match whether the task asks for a password.

The wording rule (the lead, 2026-12-05): each task's sentence says what it really does and when it helps. No speed
promise. Since 2026-12-07 a task's sentence is one short clause on a tile: the title names what it does, the sentence
says when it helps and what it costs (windows that close, minutes, hours of partial search); what to do after a run
is in its `done` line. Presence is fine where the benefit is mostly felt; a false claim is not.

## A person's own lists

SPEC section 3, rule 11. Not data in this repository: each person's own, in the app's preferences (the domain
`com.oortdrive.clean`, key `OortCleanPersonalLists`, written only by the app's Settings). The value is JSON:
`schemaVersion` (1), `keep`, `skip` and `released`, each a list of absolute paths. `PersonalLists.decode` refuses a
value that does not parse, has an unknown key, another schema version, or an entry that is not a plain absolute
path or is `/`; then nothing is removed.

| List | What it means |
|---|---|
| `keep` | A file or folder. Never offered, never ticked, never removed, nor anything inside it, nor a folder that holds it. |
| `skip` | A folder no scan enters. Shown as not looked at. Kept too. |
| `released` | Entries the person took off `keep` or `skip`. What lies under one is offered unticked until the person ticks it. Adding the entry again drops it from here. |

Where it is enforced: `Matcher` (Junk: a kept item is not listed and is named in the group's `keptByYou`; a skipped
place is not read and is named in `notLookedAt`), `AppsReader` (a kept part is shown, not removable, not ticked),
`CleanPlan.keeping` (every tab's plan, and `oortclean plan`), `RemovalEngine` (every scope, read again at the start
of each run), and the scans (`ScanOptions.avoid`, `FilesScanOptions.avoid`, the Apps sizes). An entry is compared as
written and as resolved, so a symlink does not hide it.

## Changing a rule

Change `rulesVersion` or `listVersion` (`maintenance.json` has its own `listVersion`) (the app rules have their own `rulesVersion`). Say in the pull request why the items rebuild, what was checked, and what
breaks if the rule is wrong. A change to what is ticked by default is a change to SPEC section 2 and is named in the
pull request title.

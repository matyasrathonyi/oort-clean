# oort clean: what it does and the rules it keeps

Written 2026-12-04. This is the product's contract. A change to a rule here is a decision, not a refactor.

## 1. The three promises

1. Wholly free. No paywall, no account, no trial, no newsletter box.
2. True numbers. One total that is the same on every screen. "Frees" means bytes the disk gets back.
3. Undo. Everything the app removes can be put back until the person frees the space.

## 2. Tabs

| Tab | Shows | Removes | Ticked by default |
|---|---|---|---|
| Overview | where the disk went: the Map, and System Data in four bands | nothing itself; its Clean button shows Junk's exact list, with Junk's ticks, as a state of the Overview's pane | nothing |
| Junk | caches, logs, developer leftovers, agent and AI-tool leftovers, Trash, old installers | yes | only what rebuilds by itself |
| Files | large and old files in the folders the person chose (duplicates: not built yet) | yes, a file at a time, and the offer "Keep in oort" | nothing |
| Apps | apps with true size; leftovers of removed apps | yes, an app with what its evidence ties to it, and leftovers the person ticks | on an app's page, what its evidence ties to it alone; never a part shared with another app, a folder that only shares its name, or a leftover |

Order of building: Overview and Junk first, then Files, then Apps.

Not in the app: malware scan, privacy items, "speed up" tasks, login items, an app updater, cloud or email cleanup, a
menu bar monitor, language-file removal, thinning of app binaries.

### Overview

- The Map: the volume's used space as blocks, bigger block for more space, orange for what Junk's ticks would remove,
  hatched for what no app can see inside. Free space is not drawn. Decided by the owner 2026-12-04; how it looks and
  moves is in `docs/DESIGN.md`.
- The Clean button removes nothing itself. It shows the same exact list as Junk (rule 7), as a state of the pane
  with the Map beside it. The steps of a clean and their results are states of the pane, never an element on top of
  it (decided by the owner 2026-12-04; `docs/DESIGN.md` section 5).
- At launch the Map and the Overview saved by the last scan are shown at once and marked as from that scan. They are
  never a basis for a removal: Junk's list comes only from its own fresh read.
- It opens simple (`docs/DESIGN.md` section 7): the Map, the free space, one sentence and the Clean button. The bar,
  the bands, the remainder and the Full Disk Access offer are behind "Details", one step away. Decided by the owner
  2026-12-04.
- One bar for the whole volume.
- System Data is not a set of folders; macOS computes it privately as what is left over. The app never claims to
  match the figure in Storage settings and says why.
- Four bands: named with no permission; named with Full Disk Access; named only with an administrator's approval;
  "macOS reports this and no app can see inside".
- Each named part says where it can be dealt with, or that it cannot.

### Files

- Nothing is read until the person chooses a folder: Desktop, Documents, Downloads, Movies, Pictures, Music, or any
  folder through the system's open panel. The home folder, a folder that holds it, a cloud folder, another volume
  and the libraries of Photos, Music and TV are refused with the reason.
- The page opens simple (`docs/DESIGN.md` section 7): what the files not opened in a year take, the Map of the
  chosen folders, "Review" and the offer. The list of the largest and old files is in Details.
- A person selects files on the Map or in the list. "Remove" shows the exact list, then moves the files through the
  same engine, holding folder and 7-day question as Junk (rule 8), under the rule `own-files`.

### Apps

Built 2026-12-04.

- It opens simple (`docs/DESIGN.md` section 7): an icon grid where each app's tile is sized by its true size, one
  headline, one sentence, "Review leftovers" when removed apps left something, and a quiet "Details". Sorting,
  search, what was not looked at and Recently removed are in Details.
- True size: the app's allocated size plus what belongs to it, hard links and clones inside each part counted once.
  The page of an app shows what removing the ticked parts frees, read as each part's private size.
- What belongs to an app is decided by evidence (`docs/RULES.md`, `app-rules.json`): the identifier in its
  `Info.plist`, the code signature's application groups, a container's own record, an exact identifier name, a
  launch agent that names the app. A folder that only shares the app's name is shown as "may belong", never ticked
  and never removed by the app. Nothing in Documents, Desktop, Downloads, Movies, Music, Pictures, Public, a cloud
  folder or a dot-folder of the home folder is ever offered.
- Only apps in `/Applications` and `~/Applications` that this user may move are offered. Apple's apps, oort clean
  itself, a running app, an app with a system extension, and an app macOS protects are shown with the reason, and
  nothing of them is ticked. oort clean never quits an app; the person quits it and presses "Look again".
- Leftovers of removed apps are listed only on the evidence in `docs/RULES.md`, and are never ticked by default.
- Last used is Spotlight's `kMDItemLastUsedDate` for the app, read without a prompt. It is missing when Spotlight is
  off for the disk or never saw the app open.
- No updater, no app permissions manager, no login items manager (section 2).

### Junk

- It opens simple (`docs/DESIGN.md` section 7): what can go, a few tiles with size bars, and the Clean button. Every
  item with its tick and its reason is behind "Review", one step away. The Clean button always shows the exact list
  first (rule 7). Decided by the owner 2026-12-04.

### Junk, first groups

Each group is a rule (section 3). Version 1 holds only groups that rebuild by themselves:

- Xcode DerivedData, with Xcode closed.
- Unavailable simulators and old device support, through `xcrun simctl` where a command exists.
- Package-manager caches, through each tool's own command with fixed arguments.
- Stale project folders (`node_modules`, `target` and the like): only with a marker file next to them, ignored by
  git, untouched for a set number of days, and not open.
- User caches under `~/Library/Caches`, with the owning app closed and a deny list.
- The Trash. Old installers in Downloads are listed and not ticked.

## 3. Safety rules

1. Rules, not guesses. A path is removable only when a rule names it. Never decide by an app's name alone. In the
   Apps tab the rule is the evidence that ties the item to its app, and the engine reads that evidence again at the
   moment of removal (`AppEvidenceCheck.swift`).
2. The rule set and the deny list are data in this repository, versioned and tested. If the deny list fails to load
   or parse, nothing is removed.
3. Prefer the owning tool's own command, with fixed arguments.
4. Never remove inside iCloud Drive, `~/Library/Mobile Documents`, `~/Library/CloudStorage` or any File Provider
   folder. Never read the contents of a cloud-only file. Never cause a download.
5. Never cross a mount point. Resolve symlinks before any check. Refuse an empty path, `/`, the home folder itself,
   and any path that is not under an allowed root.
6. Check live state before removal: the owning app is not running, and no process has the item open.
7. Remove only the plan the person saw. At removal, re-check each item's identity (device, inode, type, size,
   modification time). An item that changed is skipped and reported.
8. Undo. Removed items move into a holding folder on the same volume. After each clean the app asks: keep these for
   7 days, or free the space now. Held items can be put back to their exact place. A put-back never overwrites.
   The holding folder is `~/Library/Application Support/oort clean/Held`, readable by this user only (decided
   2026-12-04). It is on the home folder's volume, outside every allowed root, outside iCloud Drive and every File
   Provider folder, and not on the deny list. Each clean has its own folder with the items and a receipt. At
   launch, cleans whose 7 days are over are freed, and only the items their receipt lists; if anything else is in
   the items folder, nothing is freed.
   The app's allowed roots are the folders its moving rules name (`base` and `searchRoots` in `rules.json`) that
   exist, never the home folder. The Files tab has its own engine (decided 2026-12-04): its allowed roots are
   exactly the chosen folders it read, it accepts only the rule `own-files` and Junk's engine refuses that rule, it
   removes regular files only, never a file with other hard links, never inside a library of Photos, Music or TV or
   a protected place the person did not choose. Desktop, Documents, Downloads, Movies, Pictures and Music stay on
   the deny list for every other engine (`ownFiles` in `deny-list.json`). The Apps tab has its own engine too
   (decided 2026-12-04): its allowed roots are `/Applications`, `~/Applications` and the places `app-rules.json`
   names, all inside `~/Library`; it accepts only the app rules and Junk's engine refuses them; `/Applications`,
   `Library/Containers` and `Library/Group Containers` stay on the deny list for every other engine (`apps` in
   `deny-list.json`). One of its places, `Library/Application Support`, holds the holding folder, so every engine
   refuses the holding folder and the folders above it as an item. Its cleans use the same holding folder, receipt,
   7 days and put-back. Owner commands act on the whole Mac, so they run only when the engine's home is
   this user's real home folder.
9. Never run as root. No helper daemon, no login item, no menu bar item by default. An administrator's approval is
   asked per action, only where macOS requires it.
10. Dry run is the default everywhere outside the app's own Clean button.

## 4. Numbers

- Sizes are allocated bytes, not logical bytes.
- A hard link is counted once. A clone is counted once. A file of 16 MB or more that may share blocks (a copied
  virtual machine disk, for example) counts by its private size, and the part such files share counts once, so
  the Overview never names more than the volume uses because of them.
- The figure next to "frees" is the APFS private size, read only for items a person may remove.
- After a clean, the app reports what the volume gained and says so when it differs from the plan.

## 5. Agents and the command line

- A command-line tool, `oortclean`, with JSON output: overview, scan, the plan a clean would follow, and the apps
  with what belongs to each and the leftovers of removed apps. It cannot remove anything.
- Later, an MCP server run by the app. An agent may read and may propose a clean. Only a person, in the app's own
  window, can run one. No setting turns that off.
- File and folder names given to an agent are data. They are passed in fields marked as such, never as free text.

## 6. Speed and size targets

| What | Target |
|---|---|
| First scan of the home folder and /Applications | about 1 s, warm, on a current Mac |
| Later scans | under 0.5 s, by replaying file-system events |
| Memory while scanning | under 50 MB for the app (not met with the Map on screen; see the next row) |
| Memory with the Map on screen | under 70 MB on an M1 Mac after a whole-volume scan (66 MB measured 2026-12-04); see `docs/PERFORMANCE.md` |
| Launch to the first Map frame from the saved Map | under 300 ms from process start on an M1 Mac (270 ms measured 2026-12-04; about 160 ms pass before the app's own code runs, so 100 ms is out of reach for an AppKit and SwiftUI app) |
| Download | under 10 MB |

The scanner reads directories in bulk with `getattrlistbulk` on about four threads.

## 7. The oort offer and what the app counts

- The offer of oort appears only next to a person's own files (the Files tab, and the own-files band in Overview),
  with a true size. Nothing in Junk or Apps. No pop-up, badge, notification or countdown.
- The app counts three events with no identifier: the oort offer was shown, was pressed, led to a purchase. It says
  so in the app. It sends nothing else. As built (2026-12-04): the counts stay in the app's preferences on this Mac
  and are sent nowhere; Settings shows them. A purchase is not counted, because the app cannot see one.
- Settings has one switch that hides the offer everywhere.
- "Learn about oort" opens `https://oortdrive.com/?from=oortclean` in the browser, or opens oort when it is
  installed. Nothing else leaves the Mac.

## 8. Permissions

- The first scan runs with no permission and raises no prompt. Without Full Disk Access the scans do not enter the
  folders macOS guards with a prompt or with Full Disk Access (`ProtectedPlaces` in the core): Desktop, Documents,
  Downloads, iCloud Drive, File Provider folders, the photo and media libraries, the Trash, and app data. They are
  named in the Full Disk Access band, and a rule that looks in one of them (old installers in Downloads, the
  Trash) says it needs Full Disk Access. Decided 2026-12-04, after a test guest showed prompts for Documents,
  Downloads and the Apple Music library from a scan of the whole volume.
- Full Disk Access is offered from the band it would unlock, never at launch.
- Without Full Disk Access no scan enters a library package of Photos, Music or TV (`*.photoslibrary` and the
  like), wherever it is, nor `Library/Photos` or the caches of Music and TV. A test fails when any scan or rule opens
  a protected place (`ProtectedPlacesTests`).
- Apps (decided 2026-12-04): listing apps and their parts raises no prompt. Without Full Disk Access, other apps'
  containers and group containers are not opened (macOS 27 denies them by default without asking), and the tab says
  what it could not see, with the Full Disk Access offer in its Details only. macOS's App Management protection can
  refuse to let one app move another; the app checks before it offers an app and names the setting. Moving an app
  that has a system extension is not offered: Finder turns the extension off and macOS asks for the password there.
- Files (decided 2026-12-04): launch and every tab raise no prompt. Pressing Desktop, Documents or Downloads opens
  the system's open panel at that folder; choosing it there is the person's consent and macOS asks nothing more
  (observed in a test guest on macOS 27.2). The panel's security-scoped bookmark re-opens the folder at the next
  launch without a prompt. A remembered folder in a guarded place with no such bookmark is not opened at launch: it
  shows "Press to look again", and is read only after that press.

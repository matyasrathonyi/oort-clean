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
| Files | large and old files, duplicates | yes, and "Keep in oort" | nothing |
| Apps | apps with true size; leftovers of removed apps | yes | nothing |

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
- One bar for the whole volume.
- System Data is not a set of folders; macOS computes it privately as what is left over. The app never claims to
  match the figure in Storage settings and says why.
- Four bands: named with no permission; named with Full Disk Access; named only with an administrator's approval;
  "macOS reports this and no app can see inside".
- Each named part says where it can be dealt with, or that it cannot.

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

1. Rules, not guesses. A path is removable only when a rule names it. Never decide by an app's name alone.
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
   exist, never the home folder. Owner commands act on the whole Mac, so they run only when the engine's home is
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

- A command-line tool, `oortclean`, with JSON output: overview, scan, and the plan a clean would follow. It cannot
  remove anything.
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
  so in the app. It sends nothing else.

## 8. Permissions

- The first scan runs with no permission and raises no prompt. Without Full Disk Access the scans do not enter the
  folders macOS guards with a prompt or with Full Disk Access (`ProtectedPlaces` in the core): Desktop, Documents,
  Downloads, iCloud Drive, File Provider folders, the photo and media libraries, the Trash, and app data. They are
  named in the Full Disk Access band, and a rule that looks in one of them (old installers in Downloads, the
  Trash) says it needs Full Disk Access. Decided 2026-12-04, after a test guest showed prompts for Documents,
  Downloads and the Apple Music library from a scan of the whole volume.
- Full Disk Access is offered from the band it would unlock, never at launch.

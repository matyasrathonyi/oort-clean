# oort clean: what it does and the rules it keeps

Written 2026-12-04. This is the product's contract. A change to a rule here is a decision, not a refactor.

## 1. The three promises

1. Wholly free. No paywall, no account, no trial, no newsletter box.
2. True numbers. One total that is the same on every screen. "Frees" means bytes the disk gets back at once. Space a
   local snapshot still holds is named as later ("once macOS removes its snapshots"), never as freed (the owner,
   2026-12-05; section 4).
3. Free in one press, with care. A clean frees the space; nothing is removed that the person did not see on a list
   or tick, and the person's own files and apps are removed only after their list said it cannot be undone. A
   setting keeps removed things for 7 days instead, so they can be put back. (The owner, 2026-12-05; this replaces
   "Undo. Everything the app removes can be put back until the person frees the space.")

## 2. Tabs

| Tab | Shows | Removes | Ticked by default |
|---|---|---|---|
| Overview | where the disk went: the Map, and System Data in four bands; in Details, the person's own files as Largest, Old and Duplicates, lit on the same Map (2026-12-07, the owner chose to merge Files into the Overview) | its Clean button cleans what Junk ticked; files the person selects in Largest, Old or Duplicates; a file or a whole folder from a block's context menu on the Map, in place (2026-12-07); the offer "Keep in oort" | nothing |
| Junk | caches, logs, developer leftovers, agent and AI-tool leftovers, Trash, old installers | yes | only what rebuilds by itself, unless the person chose otherwise per rule in Settings (section 9) |
| Apps | apps with true size; leftovers of removed apps | yes, an app with what its evidence ties to it, and leftovers the person ticks | on an app's page, what its evidence ties to it alone; never a part shared with another app, a folder that only shares its name, or a leftover |

Order of building: Overview and Junk first, then Files, then Apps. Files was a tab of its own until 2026-12-07, when
the owner chose to merge it into the Overview ("Merge into Overview: one Map. Largest, Old and Duplicates become
views on Overview that light the matching files, with their list beside the Map. The Files tab goes; the sidebar is
Overview, Junk, Apps.").

Not in the app: malware scan, privacy items (one exception: browser history of the Chromium family, unticked, in Junk,
2026-12-05, below), "speed up" tasks (Tune up below is not one: it promises no speed), login items, an updater for other apps (oort clean updates itself: section 7, "Updates"), cloud or email cleanup,
language-file removal, thinning of app binaries.

A menu bar part, off by default (the owner chose "a small login item", 2026-12-05; it replaces "no menu bar monitor"
in the list above): a separate small app in the bundle that the person turns on in Settings. It shows free space,
memory with its pressure, CPU, battery and network, reads only, and hands every action to the app's window
(`docs/MENU-BAR.md`).

### Overview

- The Map: the volume's used space as blocks, bigger block for more space, orange for what Junk's ticks would remove.
  Free space is not drawn. Decided by the owner 2026-12-04; how it looks and moves is in `docs/DESIGN.md`.
- The used space the scan could not add up (the owner, 2026-12-07; it replaces the hatched block named "Not visible to
  this scan" or "Not explained" in every state). With Full Disk Access it is no block of its own: it is one part of
  "macOS and system", named "Only macOS can read", in that block's colour, not hatched. It holds folders only an
  administrator can read and the file system's own bookkeeping (and the space of local snapshots, while there is
  one), and oort clean never asks for an administrator password to read them; its hover line and "What is in System
  Data" say so. Without Full Disk Access, while places that need it were not looked at, it stays a hatched block named
  for its cause, "Needs Full Disk Access", with its size; pressing it opens the access choice, as the access line's
  "See more" does. The scan reads neither those folders nor the administrator's, so it cannot tell how much of that
  block Full Disk Access would open: the whole remainder is the hatched block, and its sentence says that a part of
  it only macOS can read. The legend names the hatch only while the hatched block is on the Map. Either way the Map's
  parts add up to the used space (`MapTests`).
- The Clean button cleans what Junk ticked, the orange blocks of the Map, in one press (the owner, 2026-12-05; it
  replaces the rule that it first shows Junk's exact list). The steps of a clean and their results are states of the
  pane, never an element on top of it (decided by the owner 2026-12-04; `docs/DESIGN.md` section 5). Each tab shows
  only the clean it started: a clean started in Junk never shows its headline on the Overview, nor the reverse; a
  clean running elsewhere shows at most as the sidebar's figure changing (2026-12-05, after the owner saw the
  Overview say "Moved to Recently removed" over the Map while a Junk clean waited).
- Nothing scans until the person asks (the owner, 2026-12-07; it replaces "the app reads the disk at launch"). A
  launch, a change of tab, a change of access or of the keep and skip lists, the menu bar part and a link read
  nothing of the disk. Instant facts of the file system, the volume's free space and size, are read at any time. One
  press of Scan reads what a launch read before: the Overview (brought up to date from the saved scan when it can),
  Junk's rules, and the apps, so no tab needs its own press. After it the app is idle: it follows no change on disk,
  in either mode of the switch (2026-12-07, the lead's measurement: the live follow redid the whole disk's totals and
  rewrote the saved index on every batch of changes, about 115% of a core for 43 minutes on a Mac where builds ran).
  A clean updates its own figures from what it removed; anything else changes the Map at the next Scan. Junk's "Scan again" and Apps' "Look again" still read their own tab; the Overview's "Scan again",
  Command-R on it and Settings' "Scan again" read all three. The person can scan again whenever they wish (the owner,
  2026-12-08): each of the three pages shows its rescan in its button row on every result, an empty one and a failed
  one, not only in Details or Review; while a read or a clean runs it is shown disabled. A put-back and a clean's "Done" read Junk again, as
  before: they follow the person's press. Settings' "Scan when oort clean opens" (off) brings back the reads at launch.
- Before any scan the Overview shows the free space as its figure ("9.4 GB free of 245.11 GB", the one true figure
  there is then, never a zero or a made-up one), the sentence "Nothing is scanned until you ask.", the quiet box the
  Map will fill with "Press Scan to see where your space went.", and Scan where Clean sits after a scan, so the main
  button never moves. Junk and Apps are the same page in their own voice (the lead, 2026-12-07): the headline "Not
  scanned yet" in words, no figure (the free space is about the disk, so it is the Overview's alone), the same
  sentence, and "Press Scan to find what can go." or "Press Scan to list your apps." in the box. The three share one
  header height and one box place and size.
- At launch the Map, the Overview and Junk's read saved by the last scan are shown at once with their age, in one
  short clause after the free space ("Scanned 2 hours ago."), on the Overview and on Junk. The sidebar shows the
  same figure as Junk's page from an earlier run's read too; the page says its age. Junk's saved read is never a basis for a removal: a Clean
  pressed on it reads the rules again first, and cleans only what that fresh read finds of what was ticked; the
  removal engine then checks every item again as for any clean (section 3, rules 1, 2, 4 to 7 and 11). What the keep
  and skip lists hold is left out of a saved read when it is shown. Apps keeps its last read between launches too
  (2026-12-08, from the lead's brief for an Apps page that shows something at once; it replaces "Apps keeps no
  read between launches"): it is shown at once with its age, under the same switch and in the same folder as Junk's, and is never a basis for a
  removal: a removal pressed on it reads the apps again first, and lists only what that fresh read ties to the app,
  of what was ticked; the engine then checks every item again. What the keep list holds shows kept; what the skip
  list holds is left out.
- It opens simple (`docs/DESIGN.md` section 7): the Map, what can go as the figure ("12.45 GB can go"), the free space
  as the quiet line under it, and the Clean button (2026-12-07, the owner: the figure was the free space, with what can
  go as the sentence). The figure is the Clean button's and the sidebar's, in every state (`CanGo`;
  `ScanOnRequestTests.theHeadlineTheCleanButtonAndTheSidebarCannotDisagree`). With nothing found it says Junk's words, "Nothing left" "that rebuilds by itself", never a
  large "Zero KB"; with something found and nothing ticked, "Nothing ticked", as Junk does. The bar, the bands, the
  remainder and the Full Disk Access offer are behind "Details", one step away. Decided by the owner 2026-12-04.
- One bar for the whole volume.
- System Data is not a set of folders; macOS computes it privately as what is left over. The app never claims to
  match the figure in Storage settings and says why.
- Four bands: named with no permission; named with Full Disk Access; named only with an administrator's approval;
  "macOS reports this and no app can see inside".
- Each named part says where it can be dealt with, or that it cannot.

- Tune up (built 2026-12-05; the owner chose to add the tasks that need an administrator too). A quiet chip in Details, in the row under
  the Map when no other line takes that row (2026-12-07), else first in Details, opens it as a state of the Overview's pane: a grid of tiles (2026-12-07; before, a list of rows with a
  button each), each task its mark, its title and one true sentence, the whole tile its button, in three bands: what runs as the person (restart the Finder, restart the Dock, reset Quick Look,
  clear the person's font caches, verify the startup disk, read only), what asks for an administrator's password
  (flush the DNS cache, empty the disk cache with `purge`, rebuild the Spotlight index of the data volume with `mdutil -E /System/Volumes/Data`), and what
  opens macOS's own place (Disk Utility for First Aid, Spotlight settings, Login Items). Which tasks need a password
  was checked in a macOS 27.2 guest: `diskutil verifyVolume` does not, also for a standard user. Nothing is read or
  run until a person presses a task's tile in the window; the command-line tool, the MCP server, an `oortclean://` link and
  the menu bar part have no way to start a task (`TuneUpHasNoOtherWayIn`). One task runs at a time; a task goes on
  when the person leaves the page, and its tile then says how it ended, as a state of the tile (a check or the attention mark, and the words in the sentence's place). A task that asks for the password carries a lock on its tile. Cancel in the password
  dialog puts the tile back at rest. The words are data (`maintenance.json`, `docs/RULES.md`); the commands are code.
  The three ask from inside the app (NSAppleScript in the app's own process, since 2026-12-05; before, a separate
  `osascript`). macOS 27.2's dialog, seen in a guest on 2026-12-05 with an ad-hoc signed build, reads "Allow
  administrator access for "oort clean"?", says "oort clean" may access and modify the person's data, and says Apple
  could not verify the app is free of malware (a notarised build is not checked yet); the prompt sentence the script
  gives is not shown. Whether that wording is acceptable is the owner's call (not decided). macOS names the caller
  in that dialog by its process name only and does not show the command, so any program named "oort clean" gets the
  same dialog; oort clean asks only right after a press in its window. The window stays live while the dialog waits
  (seen in a guest) and while the task runs, which is on a thread of its own, off the main one. The dialog has no time limit: it ends when the person answers or the app ends. Quitting
  the app with the dialog up closes the dialog, and so does the app being killed (`kill -9`, the crash case); both
  seen in a guest on macOS 27.2, 2026-12-05.
  Not built, on purpose: Launch Services rebuild, icon caches, periodic scripts, Bluetooth or audio reset, freeing
  purgeable space, thinning Time Machine snapshots, Speed up Mail, anything that repairs permissions.

### System Data by cause

Built 2026-12-05 (the owner chose it as the next feature; research found it the most asked-for thing in a Mac
cleaner). Version one names causes and sizes and removes nothing new. How each cause is measured, with public
sources: `docs/SYSTEM-DATA.md`.

- The report (`SystemDataReport`, `Sources/OortCleanCore/SystemData/`) is made from the Overview's own scan, saved
  with it, and opens no folder and starts no tool beyond `tmutil listlocalsnapshots` and `diskutil apfs
  listSnapshots -plist`, both through the hardened runner (rule 3) with a 30 second limit. No snapshot is ever
  deleted or thinned, and a test fails if any source file names a verb that does (`SystemDataTests`).
- What it explains: the used space of the volume that holds the home folder, minus the person's files (the visible
  folders of the home folder, its loose files, the Trash) and apps (`/Applications`, `~/Applications`, without the
  macOS installers). The rest is split into causes, "other app and system files" (named, in no cause) and the
  unexplained part (shown as "Only macOS can read", or "Needs Full Disk Access" without that access; section 2, "The
  Map"). Your files + apps + the measured causes + other + unexplained = the volume's used space, to the
  byte, unless the scan named more than the volume reports used, which is then said (`SystemDataReport.addsUp`).
- Each cause has a plain name, its true size by the rules of section 4 (allocated bytes, hard links and clones once,
  large files that share blocks by their private size), one sentence on what it is, whether macOS gives the space
  back by itself, the one safe action (a System Settings pane, an app, or Junk or Apps where they already offer
  it, or "nothing, this is normal"), where Storage settings may show it instead, the access that was missing, and
  its source.
- "Not measured" is a valid value and is never replaced by a guess. A cause whose places were not looked at says
  which access would show them: Full Disk Access, an administrator, or the person's skip list. Local snapshots are
  always counted and never sized: macOS gives no app their size, and their space is inside the unexplained part.
- Purgeable space (important-usage minus available capacity) and swap in use are reported beside the figures and
  never added to them: macOS already counts purgeable space as free, and swap is on macOS's own VM volume.
- The keep and skip lists hold: no scan enters a skip folder, and a cause with one names it as kept out by the list.
  No new prompt: every size comes from the scan, which enters a protected place only with the access it already
  has (section 8).
- `oortclean system-data [--json]` prints it, read only; names are in data fields (section 5). The MCP tool
  `system_data` returns the report the app saved; it never scans (`docs/MCP.md`). Neither does `why_is_disk_full`
  since 2026-12-07: it returns the app's saved Junk read with its time; `junk`, `apps`, `background_items` and
  `duplicates` say in their description that a call reads the disk now.
- In the app (2026-12-05): "What is in System Data" is a state of the Overview's stage, opened by pressing the Map's
  "Only macOS can read" or from Details; no new tab (2026-12-07: the hatched "Needs Full Disk Access" opens the access
  choice instead). How it looks: `docs/DESIGN.md` section 7.
- The report also names the person's own folders the scan did not look at (Desktop, Documents and Downloads without
  access; their bytes are in the unexplained part and so in the figure), and how many bytes of large files share
  blocks beyond what the scan counted (at most that much of the unexplained part is large files).
- Known limit, found in a test guest 2026-12-05 (`docs/SYSTEM-DATA.md`): after a local snapshot, every large file
  older than it shares blocks with it, and section 4 counts the shared part of large files once for the whole
  volume. Those files then count by their private part, and the rest moves from their folder (your files, in the
  guest) to the unexplained part, so the figure grows. The report says how much at most. Who it affects: every Mac
  with Time Machine's local snapshots, in the Overview and here. The owner chose (2026-12-05) to keep the count of
  section 4 and name the moved bytes under the snapshots: while a snapshot is listed, the "Local snapshots" cause
  says "Up to X of it is blocks of your files that a snapshot also holds" (`yourFilesBlocksUpTo`, from
  `largeFilesSharedNotCounted`). It stays unsized, so the parts still add up to the volume's used space. The figure
  is an upper bound: APFS does not say whether two large files share blocks with each other (a partial copy) or
  with the snapshot, so "at least" cannot be proven. Close by: before testers (suggested).
- Known limits: Storage settings computes its own figure privately, so the two differ, and the report says so. The
  update and simulator runtime folders under `/System/Library/AssetsV2` are taken from names seen on macOS 27.2
  and from user reports, not from Apple documentation. UTM's default folder is from a user report.

### Your own files: Largest, Old and Duplicates

Rewritten 2026-12-07: the owner chose to merge Files into the Overview. Before, these were a tab of their own, read
only in the folders the person chose there.

- The views. Details on the Overview has four segments: Everything (Details as before), Largest, Old and Duplicates.
  The simple page does not change. A view lights its files on the Overview's one Map, in the files colour, or in the
  colour of what goes when selected or ticked; everything else is drawn as quiet "Other files" blocks. Its list
  shares the middle with the Map, one row per file. The headline is the list's own total and says what it is ("in
  13 files of 1 MB or more", "not opened in a year", "in copies of the same file").
- What is read (replaces "Nothing is read until the person chooses a folder"). Nothing at file level is read until
  the person opens Largest, Old or Duplicates: not at launch, not on the simple page, not in Everything. Then the
  folders of the person's own files are read: the visible folders directly in the home folder that the Map counts as
  "Your files" (not Library, Applications, Developer or a dot folder), each that `refusal` lets through (not a cloud
  folder, another volume, a library of Photos, Music or TV, or a place on the deny list). Spotlight's last-opened
  dates are read then too. Duplicates compares the contents of same-sized files only while its view is open. The
  person's skip list is never entered and the keep list holds.
- Permission (replaces choosing folders through the open panel). With Full Disk Access every such folder is read;
  there is no per-folder choosing. Without it, a folder macOS guards (Desktop, Documents, Downloads) is read only
  when macOS allowed it folder by folder at the first-launch choice; a refused one, or one never asked, is never
  opened or asked about here, and the view names it as not looked at ("Documents is not looked at."), with "See
  more", which returns to the first-launch choice (section 8). No new permission flow.
- A person selects files on the Map or in the list. "Remove" always shows the exact list first, with the sentence
  that this cannot be undone, then removes the files through the same engine as Junk (rule 8), under the rule
  `own-files`. With "Keep removed things for 7 days" on, the sentence says they can be put back instead.
- A block's context menu (2026-12-07, the owner: "i should be able to delete a standalone block ... by right
  clicking"). A right click, a Control-click, a two-finger click or VoiceOver's "show menu" on any block of the Map,
  at any depth, in Everything and in the views, opens a menu: "Remove", then Quick Look, Show in Finder, Copy Path,
  Never Touch This. "Remove" opens the same exact list for that block alone, in place on the Overview (before
  2026-12-07 it opened the Files page): a file block is that file, a folder block is the whole folder as one item,
  with its size and how many items it holds; the Map draws that block in the colour of what goes. A folder of the
  Overview's Map is read on its own first, on that press, for its count and checks. The rest of the flow is the one
  above: the same sentence, engine, checks, holding or freeing per Settings, and result; a view's Map closes over
  what left without a new read, and the Overview's Map follows through its live read. "Remove" is disabled, never
  hidden, for a block that is no single place (a group, "Smaller files", "Other files", System Data), a folder read
  itself, a folder that holds a keep entry, a place macOS guards or a part the read did not enter, and for what the
  deny list, the cloud rules or the libraries of Photos, Music and TV refuse. In Everything it is enabled only for
  folders inside a folder of the home folder, a dot folder too (never a folder right in it, never in `~/Library`,
  where Junk and Apps remove by their rules), not Apps, macOS or System Data. The temporary choice of
  a folder's parent for one removal is gone: the engine's roots cover every such folder (rule 8).
- Known limit (2026-12-07): a whole folder's figure is its allocated size as the read counted it, not its private
  size; clones and hard links inside it may make it free less. The result after the removal shows what the disk
  really gained. Who it affects: a person removing a folder with cloned or hard-linked files. Close by: before
  testers (suggested).
- Known limit (2026-12-07): on the whole disk's Map a lit file of a few MB is smaller than a block can be drawn; it
  shows inside its folder once the person zooms in. Who it affects: a person with many small old files. Close by:
  after release (suggested).

### Duplicates

Built 2026-12-04; a view of the Overview's Details since 2026-12-07 (before, a quiet "Duplicates" on the Files page).

- The Duplicates view shows the files of 1 MB or more in the folders of the person's own files that have the same
  contents (`Sources/OortCleanCore/Files/Duplicates.swift`). Reads only: files are
  grouped by size, then by a hash of their first and last 64 KB, then by a hash of the whole file for the survivors.
- Contents are the data and the resource fork (decided 2026-12-05). Two files with the same data and a different
  resource fork are not copies, and both forks are read whole. Other extended attributes (Finder tags, the quarantine
  flag, where a file was downloaded from) describe a file, not its contents: copies may differ in them, and the copy
  that stays keeps its own.
- One file is one file: a hard-linked file is not listed at all, and a file reached twice is counted once. Symlinks are never followed. Nothing inside a package (an app, a photo library, an Xcode
  project) is compared, nor anything on the deny list, in a cloud folder or in a library of Photos, Music or TV.
- In each group one copy is kept and marked as the copy that stays (a lock in the tick's place since 2026-12-07;
  VoiceOver says "keeps"): a copy outside Downloads before one in it, then the oldest.
  The person may keep another copy instead. Nothing is ticked by default. A copy under a keep entry (section 3, rule
  11) is always the copy that stays and cannot be ticked; a second kept copy in the group is not shown.
- The figure each copy shows, and the button, is what removing it frees (section 4). A copy that is a clone of another says
  "Already shares its space" and shows what it really frees, which is little or nothing.
- "Remove" shows the exact list and that it cannot be undone, then removes the ticked copies through the
  engine of the person's own files and pane states, under `own-files`. Every copy in the plan names the copy that stays (`PlanItem.keeps`). The engine
  refuses a copy when that copy is gone, changed, outside the engine's roots, the same file, different at its first
  and last 64 KB, or in the same plan, so a group never loses its last copy (`DuplicateRemoval` tests).
- Not built, parked for the owner: replacing duplicates with clones.
- Known limit: each copy's private size is read on its own. When two copies that are clones of each other are both
  removed, together they may free more than the figure says. The figure is never more than what is freed.

### Apps

Built 2026-12-04.

- It opens simple (`docs/DESIGN.md` section 7): app tiles that fill the stage, each sized by its true size, one
  headline, "Review leftovers" when removed apps left something, and a quiet "Details". Sorting, search, what was not
  looked at and Recently removed are in Details. An app's page and what removed apps left are states of the stage.
  Changed 2026-12-07 (no sentence under the headline, the tiles fill the stage, the pages on the stage; later that
  day the parts as one calm bar, a tile's words by its size, "Runs in the background" at the end of the detail line);
  what is listed, ticked and removed did not change.
- True size: the app's allocated size plus what belongs to it, hard links and clones inside each part counted once.
  The page of an app shows what removing the ticked parts frees, read as each part's private size.
- What belongs to an app is decided by evidence (`docs/RULES.md`, `app-rules.json`): the identifier in its
  `Info.plist`, the code signature's application groups, a container's own record, an exact identifier name, a
  launch agent that names the app. A folder that only shares the app's name is shown as "May belong", never ticked
  and never removed by the app; its tick cannot be set and its whole caution shows on hover. Nothing in Documents, Desktop, Downloads, Movies, Music, Pictures, Public, a cloud
  folder or a dot-folder of the home folder is ever offered.
- Only apps in `/Applications` and `~/Applications` that this user may move are offered. Apple's apps, oort clean
  itself, a running app, an app with a system extension, and an app macOS protects are shown with the reason, and
  nothing of them is ticked. oort clean never quits an app; the person quits it and presses "Look again".
- Leftovers of removed apps are listed only on the evidence in `docs/RULES.md`, and are never ticked by default.
  The list (`docs/DESIGN.md` section 7) has one row per removed app, named from its identifier, with the identifier
  itself under the name. Its tick ticks every part of that app, only when the person presses it. Opening the row shows
  each part with its own tick, the reason the app is called removed, how each part was tied to it where its path
  does not show that, and its path. Changed 2026-12-07 from one card per app that repeated those sentences on every
  part; what is listed, what is ticked and what is removed did not change.
- Last used is Spotlight's `kMDItemLastUsedDate` for the app, read without a prompt. It is missing when Spotlight is
  off for the disk or never saw the app open.
- No updater for other apps and no app permissions manager (section 2).
- What runs in the background (built 2026-12-05). A quiet "Runs in
  the background" control opens a state of the Apps pane, not a tab: one block per item, in three sections, what
  removed apps left first, then what belongs to an installed app (each block with the app's icon), then what is
  tied to no installed app. Pressing a block opens its page: how it runs, who signed it, the app it belongs to and
  why, whether its program is still on the Mac, and why oort clean leaves it alone when it does. An app's page says
  "Starts at login" or "Runs in the background" when that is true, and "Can run in the background when you turn it
  on in the app" when the app only carries a login item or a background part.
- The page answers each of those with a mark and a few words, not sentences (changed 2026-12-07 from a card of
  facts and two sentences about the button): the app's icon and name as its title, three tiles (Runs, Program,
  Signed), and under them "oort clean leaves it alone." with the reason, "Left by a removed app." with what it
  names, and "Another background item uses the same name." when true. Its paths, label and command are one quiet
  line, selectable, with Show in Finder in its context menu. A label or file name is never a title: it is tidied
  for reading and kept as the quiet line. What each button does and which item is offered which action did not
  change.
- It is read only from files any app may read without a prompt: `~/Library/LaunchAgents`, `/Library/LaunchAgents`,
  `/Library/LaunchDaemons`, and `Contents/Library/LoginItems`, `LaunchAgents` and `LaunchDaemons` inside the apps in
  the app folders. Never macOS's Background Task Management store or the tool that prints it (both ask for an
  administrator), never anything that asks for a permission (`BackgroundItems.swift`, checked by a test). Nothing is
  read at launch: the list is read when the person opens it or an app's page.
- Every path is resolved one part at a time before anything is opened, stat'd or signature-read (`SafePath`), and a
  path that leads, as written, through a link or through `..`, into a place the scan engine guards
  (`ProtectedPlaces`), a cloud folder or a file not downloaded is not touched. Its item says "In a place oort clean
  does not read", is never called gone, and is never removed; "Turn off" and "Turn on" stay, as they read nothing
  there. A `BundleProgram`, a linked `Contents/Library` or a login item that leads out of its app is not read. A
  plist over 1 MB, a link, a FIFO, and more than 1000 entries in one folder are not read (`SmallFile`; the same kind
  of bound holds for Info.plists, containers' records and other apps' preferences, at 4 or 16 MB). Decided
  2026-12-05 after a hostile review.
- Who signed a program is read at its real path and checked by macOS's Security framework against Apple's root
  (`anchor apple generic`, without the bundle's other files): a self-made certificate names nobody. An item is called
  "Made by Apple" only on evidence: its plist in macOS's own folder, or a program that meets `anchor apple`, lies in
  macOS's own folders and is not one of its tools. A copy of a macOS program kept elsewhere is treated as a macOS
  tool. A plist that runs a macOS tool (a shell, an interpreter) is described by what it runs. A `com.apple` label
  proves nothing: in the person's own folder such an item can be turned off and on, elsewhere it is left alone with
  "Its label starts with com.apple". It is still never a removed app's leftover. Decided 2026-12-05 after a hostile
  review; replaces "read from its signature without checking it" and "a `com.apple` identifier" below.
- An item belongs to an app only on evidence: it is inside the app, its program is inside the app, its plist names
  the app in `AssociatedBundleIdentifiers`, or its label is the app's identifier. A plist whose program is a macOS
  tool (a shell, an interpreter) is not called Apple's for that.
- Left by a removed app: one of the plists in the three folders whose program path is absolute and gone, which no
  installed app names and Launch Services knows nowhere else. A program on another volume, in a place macOS guards
  or in a cloud folder is not looked at, so it is never called gone. Those in `~/Library/LaunchAgents` also count in
  "Review leftovers", never ticked by default.
- Each item's page has one action (added 2026-12-05). The person's own agents in `~/Library/LaunchAgents`: "Turn
  off" (`launchctl bootout`, then `launchctl disable`, which "persists across boots" by launchctl(1)) and "Turn on"
  (`launchctl enable`; it starts at the next login). An agent left by a removed app: "Remove", which shows the exact
  list first, with "This cannot be undone." unless removed things are kept; the press stops it (`bootout`) and then
  the Apps engine removes the plist with every check it has (identity, receipt, keep and deny lists, and the
  evidence read again: the label is the one shown and the program is still gone, `launchAgentProgramGone`). If the
  stop is refused, nothing is removed. Everything else (in `/Library`, inside an app, Apple's, on the leave-alone
  list): "Open Login Items", which opens Login Items & Extensions in System Settings. No administrator's action.
- launchd keeps one job per label in a domain, and launchctl names the label, not the plist. A plist whose label
  another item read also uses (another plist, an app's background part or login item, or one of macOS's own agents
  by name) says "Another background item uses the same name." and is not offered "Turn off". At every action the app
  first asks launchd which plist the job came from (`launchctl print`, its `path`) and acts only on a job from this
  very plist; a job with the same label from anywhere else keeps running and stays turned on, and a removed app's
  plist is then removed as a file only. A job that is not loaded is not stopped; "Turn on" and "Turn off" still set
  launchd's list for it. An answer that cannot be read changes nothing. Decided 2026-12-05 after a hostile review.
  Checked in a macOS 27.2 guest the same day, with the control code itself: a leftover sharing its label with another
  user agent, and one sharing it with a `/Library/LaunchAgents` agent, were stopped and removed while both other jobs
  kept running with the same process and stayed off the turned-off list; an own agent turned off and on; a true
  leftover was stopped. Not checked: a dataless file on the way (no test makes one).
- launchctl runs as rule 3 says, as `/bin/launchctl` with a fixed list of arguments in this user's session domain
  (`gui/<uid>`), never another domain. The one part that is not fixed is the label, which is read again from the
  plist at the moment of the action: a regular file directly in `~/Library/LaunchAgents`, owned by this user, whose
  label is the one shown and has only letters, digits, dots, hyphens and underscores; never a file's name
  (`BackgroundControl.swift`). Whether an agent is turned off is read with `launchctl print-disabled` by the app only;
  the command-line tool and the MCP server start no program and leave it unknown. Tests, renders and the Dev build's
  dummy mode never run launchctl.
- Checked in a macOS 27.2 guest (2026-12-05): an agent turned off stayed off after a clean shutdown and a new login,
  and ran again after "Turn on" and a restart. After a forced power-off right after "Turn off" it came back: launchd
  had not yet saved its list. A Mac that loses power at that moment shows it on again, and the person can turn it
  off again.
- App extensions (Finder, Safari, Quick Look and others) are not listed or changed here: System Settings manages
  them. Whether `pluginkit` can turn one off without a prompt and for good was not checked.
- Never offered for any action, and marked with the reason: Apple's items (on the evidence above; a `com.apple`
  identifier outside the person's own folder), security software, VPNs and network filters, device management (the
  `backgroundLeaveAlone` list in `app-rules.json`, `docs/RULES.md`), oort clean's own, and anything of an app with a
  system extension. If the list does not load, every item is left alone.

### Junk

- It opens simple (`docs/DESIGN.md` section 7): what can go, the pile (one block per rule that found something, sized
  by what it frees; `docs/DESIGN.md` section 8), and the Clean button. Pressing a block opens that rule's items in
  place. Changed 2026-12-04 from a few tiles with size bars. Every item with its tick and its reason is behind
  "Review", one step away. Decided by the owner 2026-12-04. The Clean button goes straight to work: Junk holds only
  what rebuilds by itself, and "Review" shows the list for a person who wants it (the owner, 2026-12-05, "as
  CleanMyMac does"; it replaces "The Clean button always shows the exact list first"). One exception: when the
  person ticked browser history in Review, the press shows the exact list first (rule 8).
- Lists show a readable name on one line, not a raw folder name (2026-12-07, `docs/DESIGN.md` section 8, "One row for
  every list"): an app's cache is named for its app, a build folder for its project. The raw path is one hover away.
  The Map does the same for the places of the disk (2026-12-07, `docs/DESIGN.md` section 1, "The Map"): a place macOS
  or apps keep has a plain name from one table, a person's own folder keeps its real name, and the path is in the
  detail line and the block's Copy Path.
  The exact list groups items under their rule, and a tool's own cleanup says once, on its group, that it cannot be
  put back. Rule 8's sentence that the person's own data cannot be undone stays the review's sentence.
- A tool's own cleanup (2026-12-09, after a real clean: the read after Done ticked two tools that had just run, the page
  offered their folders' 1.68 GB with a filled Clean, and the second run freed nothing). The tool decides what goes of
  its folder, so no figure is promised for it (promise 2): its folder's size is never the headline, the Clean button's
  or the exact list's figure; with only tools ticked the headline counts what Clean runs, "1 tool cleanup" or "2 tool
  cleanups" (the owner, 2026-12-09; it replaces "Nothing on the pile", which contradicted the filled Clean). A tool's cleanup
  that ran from the app and exited 0 is not ticked by default again until it is due: 7 days after the run, or once a
  read measures its folder a tenth and at least 100 MB larger than after the run (decided by the builder, revertible).
  Until then it is left unticked in Review like any item not ticked by default, and can be ticked there. The record
  is `tool-runs.json` (section 10), so a relaunch keeps it. A first read ticks tools as before. When nothing oort
  clean deletes is ticked and no tool is due, Clean is not offered. The result of a run in which only tools ran names
  them and says what the disk measured ("Unavailable simulators and uv cache ran their own cleanups. Measured on the
  disk before and after, the free space did not grow."), with the measured gain as "freed" only when it grew.
- Browser history (added 2026-12-05, `docs/RULES.md`, "Browser history"): its own group, "Browser history", never
  ticked by default, whatever Settings say. For Chrome, Edge, Brave, Vivaldi and Arc it takes each profile's
  `History` database and its journal, only while that browser is closed; nothing else of the profile. Safari,
  Firefox and Zen are not cleaned: Review shows one row for each that is installed, with a button that opens it, and
  says to clear history there. Known limits: on macOS 27.2 Chrome's, Edge's and Brave's data folders are guarded
  (`com.apple.macl`), so their history shows only with Full Disk Access; without it the group shows nothing and
  nothing asks. A real clean was seen in a test guest for Vivaldi only (signed in, bookmarks kept, history empty);
  Chrome's needs Full Disk Access there, which the guest's driver cannot grant, so it is not tested; Edge, Brave and
  Arc were seen, not cleaned. Opera is left out, its profile not seen. Who it affects: everyone who uses these
  browsers. Close by: before testers (suggested).

### Junk, first groups

Each group is a rule (section 3). Version 1 holds only groups that rebuild by themselves:

- Xcode DerivedData, with Xcode closed.
- Unavailable simulators and old device support, through `xcrun simctl` where a command exists.
- Package-manager caches, through each tool's own command with fixed arguments.
- Stale project folders (`node_modules`, `target` and the like): only with a marker file next to them, ignored by
  git, untouched for a set number of days, and not open.
- User caches under `~/Library/Caches`, with the owning app closed and a deny list.
- The Trash. Old installers in Downloads are listed and not ticked.

Added 2026-12-05 (`docs/RULES.md`, "Developer and downloaded-tool rules"), each from the tool's own documentation:
pip, pnpm, Go module, CocoaPods and Cargo caches, JetBrains caches and logs, VS Code's code cache and logs, the
simulators' library caches. Ticked by default: pnpm's unused packages, Cargo's unpacked sources and git checkouts
(rebuilt offline), JetBrains logs, VS Code's code cache and logs. Browsers that tests downloaded (Playwright,
Puppeteer) and Hugging Face models are listed and never ticked: they come back only by a download. Cargo has no
cleaning command, so its rules move folders to the holding folder. A folder one rule names is never an item of
another rule. The sessions, transcripts, memories, settings and credentials of agent tools are denied whole.

Added 2026-12-05 (`docs/RULES.md`, "Browser caches"): the HTTP and code caches of Chrome, Edge, Brave, Vivaldi, Arc,
Opera, Firefox, Zen and Orion, every profile, and Safari's when oort clean has Full Disk Access; one group per
browser ("Chrome cache"), ticked by default, each only while that browser is closed ("Quit Chrome to clean this").
Never cookies, site storage, sessions, history, passwords, autofill, extensions, bookmarks or settings: the owner's
rule is that a clean never signs anyone out of a site. Known limits: the cache folders of Edge, Brave and Vivaldi
were seen once in a test guest and are derived from Chromium's source; Arc, Opera and Zen were seen in that guest
only, as no vendor documents them. A clean in that guest kept Chrome, Brave, Firefox and Zen signed in to a test
site; Edge, Vivaldi and Arc were not signed in there, so that is not tested for them, and Safari's rule with Full
Disk Access is not tested. The browsers' data folders are denied for every engine, so removing a browser in Apps
leaves its profile. Close by: before testers (suggested).

## 3. Safety rules

1. Rules, not guesses. A path is removable only when a rule names it. Never decide by an app's name alone. In the
   Apps tab the rule is the evidence that ties the item to its app, and the engine reads that evidence again at the
   moment of removal (`AppEvidenceCheck.swift`).
2. The rule set and the deny list are data in this repository, versioned and tested. If the deny list fails to load
   or parse, nothing is removed.
3. Prefer the owning tool's own command, with fixed arguments. Every tool oort clean starts runs with no shell, an
   environment it sets whole (nothing of its own environment passes), standard input from `/dev/null`, and in its own
   process group (`ProcessCommandRunner`). No tool in `/usr/bin` that belongs to the developer tools (`git`, `xcrun`)
   starts unless `xcode-select -p` finds the tools, so macOS never shows its install dialog. The check that git
   ignores a project folder runs the developer tools' git with every place a repository could name a program
   switched off, no system or global configuration, and a 10 second limit; any doubt leaves the folder not offered
   (`GitIgnoreCheck`, decided 2026-12-05 after a review found `git check-ignore` ran a repository's
   `core.fsmonitor`). One narrow exception to "no shell" (2026-12-05, Tune up): the three administrator tasks each run one constant
   AppleScript line with NSAppleScript inside the app, on a thread of their own, one at a time; its `do shell script
   ... with administrator privileges` runs `/bin/sh -c` as root with one constant line per task: absolute tools,
   each under `env -i`, no value joined in. Only in `Elevation.swift`, whose SHA-256 is pinned in
   `scripts/budgets.tsv`; the lines are tested word for word (`ElevationTests`). A folder only the person's own global ignore file ignores is still not offered, and says so
   (2026-12-05).
4. Never remove inside iCloud Drive, `~/Library/Mobile Documents`, `~/Library/CloudStorage` or any File Provider
   folder. Never read the contents of a cloud-only file. Never cause a download.
5. Never cross a mount point. Resolve symlinks before any check. Refuse an empty path, `/`, the home folder itself,
   and any path that is not under an allowed root.
6. Check live state before removal: the owning app is not running, and no process has the item open.
7. Remove only the plan the person saw. At removal, re-check each item's identity (device, inode, type, size,
   modification time). An item that changed is skipped and reported.
   An object that takes an item's place between that check and the move (an app replaced the item) is moved back to
   the item's place. When something else has taken that place too, the object stays held under its own identity, and
   no free ever deletes it: not "Free now", not the free at the end of a clean, not the free after 7 days (2026-12-07,
   after a review found that a later free deleted it). The receipt marks it on its own line (`swap`), and every free
   deletes only an object whose inode is the one its receipt entry records, on the device of the holding folder as
   read at that moment, never the device number stored earlier (a volume can get another device number after a
   restart; 2026-12-07, after a re-check found such an item marked swapped for good). What a person sees: the
   entry is in Recently removed under its clean like any held item, with its place, its size and "Put back". "Free
   now" frees the rest of that clean and leaves it; in Junk the result then says "1 item could not be deleted or put
   back. It stays in Recently removed." (the sentence any item that stays held gets). Its reason, in the journal and through
   `oortclean mcp`, is "Not what you chose: it took the item's place during the move. It is never freed. It can be put
   back.", and the journal writes it as held. "Put back" moves it to its place when the place is free; while the place
   is taken it stays held and the result says so ("1 item was not put back. A put-back never overwrites, and the item
   stays held."; Files says "file"). No new sentence is shown in the window. It has no expiry: it stays held until it is put back, and its clean shows its "Kept until" date
   after that date has passed (suggested: the owner has not decided this).
8. Free, and recoverable midway. A clean frees the space without asking (the owner, 2026-12-05: "i think freeing
   space should be the main and only action ... so the keep for 7 days makes little to no sense"; it replaces his
   earlier "Ask each time": keep these for 7 days, or free the space now). The engine still moves each item into a
   holding folder on the same volume and checks it there, then deletes it (`RemovalEngine.runAndFree`, one hold of
   the lock for the whole clean), so a failure midway leaves the item whole. What could not be deleted is put back
   where it was, and the person is told, unless its delete began (below); what can be neither deleted nor put back
   stays held and shows in Recently removed. When nothing stays held, the clean leaves no folder behind. A person's own files, copies, an app with
   its parts and browser history the person ticked in Junk always show their exact list first, with the sentence that this cannot be undone; rebuildable Junk does
   not. Settings has one switch for this, "Keep removed things for 7 days", off by default. On, a clean holds what it removed
   for 7 days and says so, with "Put back" and "Free now"; "Recently removed" exists. Off, Recently removed and its
   entries are hidden unless something is still held from before (then they show until emptied, with "Free now").
   Items held before this change stay held and reachable, and are freed when their 7 days are over.
   Held items can be put back to their exact place. A put-back never overwrites.
   The holding folder is `~/Library/Application Support/oort clean/Held`, readable by this user only (decided
   2026-12-04). It is on the home folder's volume, outside every allowed root, outside iCloud Drive and every File
   Provider folder, and not on the deny list. Each clean has its own folder with the items and a receipt. The
   receipt names each item on the disk before it moves into the holding folder and says where it ended after (a
   write-ahead log, `ReceiptLog.swift`, 2026-12-07), so after a kill or a crash at any instant every item is either in
   its place or held and listed; the next clean, put-back or free closes what the killed one left open by looking up
   that one held name in the items folder, and opens no held item. A free names each delete on the disk before it
   starts and closes it after (2026-12-07). A delete begins by renaming the held item to a second name in the same
   folder, so whether it began is read from the disk, never from the receipt alone (2026-12-07, after a re-check found
   that recovery deleted an item whose delete never started, also one the person had put on the keep list since): an
   item still under its held name was never touched, stays held, can be put back, and goes through every check of
   the next free again, the keep list included; an item under its second name is never offered for put-back, and the
   next clean, put-back or free finishes deleting it, only when it is still the object its receipt entry records. A
   delete that began and cannot finish (a locked file inside) is never put back and never counted as held: the
   receipt and `oortclean mcp` list it as not deleted, a later free tries again, and its reason, in the journal and
   through `oortclean mcp`, is "Its delete began and could not finish, so it cannot be put back. A later free tries
   again." A later free is "Free now" on its clean, "Free now" on its own row (it tries that clean's unfinished deletes
   and frees nothing held), "Free now" in Settings, and the pass at every launch, whatever its clean's "Kept until"
   says (2026-12-07, after a third review found such an item hidden for 7 days: Recently removed did not list it, no
   figure counted it, and only the free after 7 days tried again). One attempt per launch and per press; a delete that
   fails again stays as it is and says nothing at launch. A try that changed nothing on the disk (nothing of the item
   deleted, nothing renamed) writes no run into the journal, and a clean with nothing left to try (only items on the
   keep list whose delete may have begun, below) is not opened at all: no lock, no receipt line, no journal run
   (2026-12-07, after a review found the launch pass writing a run at every launch, forever). What a person sees:
   Recently removed lists it under its clean on the one-line row of every list, with the attention mark, its size and
   "Could not finish deleting. It cannot be put back." Each clean has one "Free now" (2026-12-07, after a review
   found two side by side): a clean that also holds items has its own, which frees those and tries the delete again;
   one that holds nothing else has it on its first such row. The result of the clean or the free says "1 item could
   not finish deleting, so it cannot be put back. Free now in Recently removed tries again." Its size is what is left
   of it in the holding folder, read without following a link, without crossing onto another volume, without entering
   a cloud-only folder, and without entering a folder whose place before the clean is on "Don't look inside"; an item
   that was in such a folder is not read and shows the size its receipt recorded. No figure of what can be put back
   counts it: "Held now" in Settings leaves it out, and it has its own row there, "Could not finish deleting", "cannot
   be put back"; Recently removed's figure, beside its heading, is what can be put back, as "Held now" is, and is not
   shown when nothing can be (2026-12-07; it counted every row before).
   When a free's own delete fails before anything of the item was deleted, the item is
   whole: it is held again, and a clean that frees puts it back.
   Logs of earlier builds (2026-12-07). Since then the writer puts a `format` line into a clean's log each time it
   opens it. A build of PR 82 deleted under the held name and closed a delete that failed with `held`, and the build of
   PR 83 closed an open `freeing` over an item still under its held name with `held` too. So a `freeing` that comes
   before the log's first `format` line, over an item still under its held name, open or closed with `held`, may be
   hollow: it is never offered for put-back and never counted as held; a free deletes it unless it is on the keep list;
   on the keep list it stays and is never put back. It is shown on the same row as a delete that could not finish,
   with its own sentence, "On your keep list, so it is not freed. It cannot be put back.", and no "Free now"; the
   result of a free says "1 item is on your keep list, so it was not freed. Its delete may have begun, so it cannot be
   put back." (2026-12-07; before, both said "Free now" tries again, which the keep list never lets happen). The
   build of PR 83 wrote no `format` line either, and in its logs that shape means a delete that never began; the two
   cannot be told apart, so both are treated this conservative way. No build of PR 82 or PR 83 was ever released.
   After a power loss,
   lines not yet on the disk can read back as NUL bytes; such a stretch is skipped and the items folder answers for
   the lines it covered, while any other damage makes the receipt unreadable and frees nothing
   (`ReceiptLog.swift` says which lines may be skipped and why). Checked with SIGKILL at every step of a move and of a
   delete, and with an object swapped in during a move, in temporary folders (`docs/PERFORMANCE.md`, "The receipt's
   log"); not yet with the app in a guest. At
   launch, cleans whose 7 days are over are freed, and only the items their receipt lists; if anything else is in
   the items folder, nothing is freed. A held item under a keep entry (rule 11) is never freed, by hand or after 7
   days: it stays held, can be put back, and the person is told; if the lists cannot be read, nothing is freed.
   One clean, put-back or free runs at a time on this Mac: the engine holds an exclusive lock on the holding folder
   while it changes anything, and a second start, from any tab or process, changes nothing and says so. A holding
   folder that is missing or is a link changes nothing either, and says that instead (2026-12-05). An owner's
   command runs while the lock is held, so it is stopped after 15 minutes with every process it started, reported
   as failed, and the lock is released (`ownerCommandTimeout`, decided 2026-12-05 after a re-check found a hang
   blocked every clean until relaunch).
   The app's allowed roots are the folders its moving rules name (`base` and `searchRoots` in `rules.json`) that
   exist, never the home folder. The person's own files have their own engine (decided 2026-12-04): its allowed roots
   are the folders directly in the home folder, dot folders too, except Library and Applications, each that `refusal`
   lets through (2026-12-07, when the owner chose to merge Files into the Overview; it replaces "exactly the chosen folders
   it read"), it accepts only the rule `own-files` and Junk's engine refuses that rule, it
   removes regular files, never a file with other hard links, and whole folders as one item (2026-12-07, the owner,
   for a block of the Map; it replaces "regular files only"), never inside a library of Photos, Music or TV or a
   protected place macOS has not allowed. A folder is refused when it is one of its roots, or holds a place macOS guards, a library of Photos, Music or TV, a keep or skip entry, a deny entry, a mount point,
   a firmlink, a cloud-only item or a part that cannot be read, or when a process has anything in it open; held, it
   is put back whole (`FolderRemovalTests`). Desktop, Documents, Downloads, Movies, Pictures and Music stay on
   the deny list for every other engine (`ownFiles` in `deny-list.json`). The Apps tab has its own engine too
   (decided 2026-12-04): its allowed roots are `/Applications`, `~/Applications` and the places `app-rules.json`
   names, all inside `~/Library`; it accepts only the app rules and Junk's engine refuses them; `/Applications`,
   `Library/Containers` and `Library/Group Containers` stay on the deny list for every other engine (`apps` in
   `deny-list.json`). One of its places, `Library/Application Support`, holds the holding folder, so every engine
   refuses the holding folder and the folders above it as an item. The journal's folder (section 10) is refused the
   same way, with everything inside it and every folder above it (code `journal`), so a clean can never remove its
   own record (2026-12-07). Its cleans use the same holding folder, receipt,
   freeing, and with the switch on, 7 days and put-back. Owner commands act on the whole Mac, so they run only when the engine's home is
   this user's real home folder.
9. The app never runs as root, and nothing privileged stays: no helper daemon, no `SMAppService.daemon`, no privileged
   helper tool, no job submitted to launchd, nothing installed in `/Library`. No login item and no menu bar item by
   default. An administrator's approval is asked per action, through macOS's own dialog, only where macOS requires
   it, and only in one source file, `Sources/OortCleanCore/TuneUp/Elevation.swift` (named in `scripts/budgets.tsv`;
   written 2026-12-05 for Tune up), which runs fixed commands and builds none from a value. The password is asked by
   macOS's own dialog at every press; the app never sees or keeps it (the `system.privilege.admin` rule is not
   shared between processes, and a second press in the same process asked again in a guest on 2026-12-05).
   `scripts/budgets.sh` and `swift test` fail when that file differs from the SHA-256 pinned in
   `scripts/budgets.tsv`, so any change to what runs as root is a change to a budget line a reviewer must read; when
   any other source names a way to an administrator's dialog (NSAppleScript, osascript, the admin clause in any
   spelling, Authorization Services, `security execute-with-privileges`, `authopen`, `sudo`) or finds code by a name
   (`dlopen`, `NSClassFromString`, `dlsym` outside the snapshot reader); when a source outside Tune up's folder names
   the elevation file's types; and when that file holds more than its three fixed lines, a backslash, joined or
   formatted strings, or anything that puts a privileged part in place. The app binary may hold only what that file
   uses, the menu bar part none of it. This gate is a tripwire for mistakes and a forcing function for review, not
   proof against deliberate evasion. Changed 2026-12-05 from "no elevation at all", for a Tune up module; the pin
   and the in-app ask the same day, after two hostile reviews. The menu bar part (`docs/MENU-BAR.md`) is
   registered as a login item only when the person turns on "Show in the menu bar", from Settings, and
   unregistered when it is turned off; it never cleans. Changed 2026-12-07: at the app's launch, only while a menu
   bar switch is already on, the app registers it afresh once when the running one is not this build or is not
   running, so an update reaches it (`docs/MENU-BAR.md`, "After an update").
10. Dry run is the default everywhere outside the app's own Clean button.
11. A person's own lists (decided 2026-12-05 by the builder, from research that people want to name what a cleaner
    must never touch, for example `~/.ssh`). In Settings a person adds files and folders to a keep list and folders
    to a skip list, through the open panel, and removes them with a button. Nothing under a keep entry, nor a folder
    that holds one, is offered, ticked or removed: Junk does not list it, the Apps tab shows it unticked and not
    removable, every tab's plan leaves it out, and the removal engine refuses it again, whatever rule or tab
    put it in a plan. In Largest, Old and Duplicates a kept file is not listed and cannot be selected
    (decided 2026-12-05; before, it was listed and dropped from the plan). An owner's command whose folder overlaps an entry does not run. No scan enters
    a skip folder; its size is shown as not looked at, never guessed, and it is kept too. If the lists cannot be
    read, nothing is removed and no scan of the home folder runs. A change in Settings reaches the open tabs at once:
    Largest, Old and Duplicates hide or show the files, Junk reads again, and a new skip folder restarts the Overview's live read
    without it. The Apps tab follows at its next read. Taking an entry off a list ticks nothing: what lies
    under it comes back unticked until the person ticks it. The lists are in the app's own preferences;
    `oortclean keep list` shows them and the command-line tool cannot change them (`docs/RULES.md`).

## 4. Numbers

- Sizes are allocated bytes, not logical bytes.
- A hard link is counted once. A clone is counted once. A file of 16 MB or more that may share blocks (a copied
  virtual machine disk, for example) counts by its private size, and the part such files share counts once, so
  the Overview never names more than the volume uses because of them.
- A file counted once across folders is shown in one folder: of the folders that hold it, the one whose path sorts
  first. The same tree gives the same folder sizes on every scan, whatever the order the scan found folders in.
- Local snapshots (the owner, 2026-12-05, "Clean, say it comes later"). While a snapshot holds a file's blocks, its
  private size leaves them out, so it frees nothing at once. Such an item carries two true figures: what it frees
  now, and what it frees once macOS removes its snapshots ("Frees nothing now, up to 300 MB once macOS removes its
  snapshots."). It stays ticked by default like any other rebuildable junk, in Junk and wherever "frees" is shown
  (Apps, Largest, Old, Duplicates, the command-line tool, the MCP tools as `freesLater`). Held is decided on evidence only
  (`PrivateSize.heldBySnapshots`): the volume lists a snapshot taken after the file was made (fs_snapshot_list,
  no privilege, already read for the figure below), the file frees less than it takes, it has one name and APFS
  does not flag it as able to share blocks with another file. When the snapshots cannot be listed nothing is said.
  The totals (the pile, the Clean button, the sidebar) are the "up to" figure; when part of it is held, one line
  under it says how much comes at once and how much later. The review says once when macOS removes a snapshot. The
  done state shows the disk's measured gain and one sentence with the held amount as later, never as gained.
  oort clean never deletes or thins a snapshot, and never points to a command that does.
- Who removes the snapshot decides what is said (2026-12-05, fixes a re-check finding). Snapshots are told apart by
  name. Only Time Machine's local snapshots (`com.apple.TimeMachine.*`, also what `tmutil localsnapshot` makes) count
  as "later": macOS removes them by itself. A snapshot another app made (any name outside `com.apple.`, for example a
  backup app's) can stay for weeks: an item it holds gets no "later" figure and no Time Machine sentence, its line says
  "Frees nothing while another app's snapshot holds it." (or "Frees only 120 MB while another app's snapshot holds
  the rest."), and it is not ticked by default.
  macOS's update snapshots (`com.apple.os.update-*`) and any other `com.apple.` name: Apple does not document that
  macOS removes them from the Data volume by itself, and some stay, so they count as unknown: only what frees now is
  said. A file is held by every snapshot taken at or after it was made (a second of margin); it comes back later only
  when all of those are Time Machine's (`PrivateSize.held`). An item another app's snapshot holds any part of gets no
  later figure at all.
- The "later" figure is checked again at clean time (`CleanPlan.laterStill`): the snapshots are read again after the
  gain was measured, and an item's "later" stays only while Time Machine's newest snapshot of the reading, or a newer
  one, is listed and no other snapshot was taken since. What the done state names as later is never more than the
  removed items took minus the measured gain. The done list's rows ("See what was removed") show the review rows'
  figure and line, in the past tense ("Freed nothing now, up to 300 MB once macOS removes its snapshots.").
- The figure next to "frees" is what removing the item gives back, read only for items a person may remove. It is
  the APFS private size, plus what that size leaves out: a resource fork, and the storage of a file kept with
  transparent compression (most files in apps; their private size reads 0). That part counts only when the file
  provably owns it: one link, not a clone, and no snapshot of its volume taken since the file was made
  (`PrivateSize.frees`, decided 2026-12-05). Otherwise the figure is the private size, a lower bound. It is never
  above the allocated size, and hard links and clones still count once. The after-clean report, read from the
  volume before and after, is the truth.
- A hard-linked file frees its space only when every one of its names goes. In the "frees" figure it counts only
  when the item holds as many of its names as its link count (`st_nlink`), so a name outside what was read is never
  missed; otherwise it counts 0 (decided 2026-12-05, after removing one of two names was shown to free the file's
  size). An item that frees nothing for that reason says "Another name for this file stays, so removing this one
  frees no space." in Junk's row and on an app's part. Largest and Old list no hard-linked file, Duplicates offers
  none, and the engine of the person's own files refuses one.
- Known limit: each item is read on its own. Two names of one file in two items of the same clean each say 0;
  together they free the file. The figure stays below what is freed, and the done state shows the measured gain.
  Who it affects: a clean that removes every name of a hard-linked file through separate items. Close by: after
  release (suggested).
- After a clean, the app reports what the volume gained and says so when it differs from the plan.

## 5. Agents and the command line

- A command-line tool, `oortclean`, with JSON output: overview, System Data by cause, scan, the plan a clean would follow, the apps
  with what belongs to each and the leftovers of removed apps, what runs in the background (`oortclean background`), and the duplicates in given folders. It cannot remove
  anything. It honours the person's keep and skip lists (section 3, rule 11), lists them with
  `oortclean keep list`, and cannot change them.
- An MCP server, `oortclean mcp`, built 2026-12-05 (`docs/MCP.md`): a subcommand of the command-line tool over
  stdio, not run by the app, so nothing listens on a port. It only reads. Only a person, in the app's own window,
  can run a clean. No setting turns that off. A Settings switch turns the server's answers off (section 9). A test reads the server's sources and fails if they name a way to
  remove, move, write, start a program or open a connection, and another calls every tool and finds the home
  folder unchanged.
- Agents get a read-only server and skills, no proposals (decided by the owner 2026-12-05, after using the Dev app:
  "i think we can get rid of this agent recommendation instead have useful skills and an mcp for the agents to
  connect to it"). This replaces the decision of 2026-12-05 that an agent may propose a clean, shown as a line in
  the sidebar that opened a review. The proposals, their folder, the sidebar line, `propose_clean`,
  `proposal_status` and the engine's last-copy rule for agents' plans are gone. An agent tells the person what would
  go and how much, and `hand_to_person` gives it the words and the link `oortclean://junk` (the Dev build:
  `oortclean-dev://`), which only brings the app forward at a tab and takes nothing else (`AppLink`). Agent skills
  that use the server are in `skills/`; how to connect both is in `docs/AGENTS-USE.md`.
- The tests, the offscreen renderer and the Dev build's dummy mode never write this Mac's `~/Library`: they keep
  preferences in memory and their own files in a temporary folder (`Services.live(support:preferences:)`), and a
  guard (`RealHomeGuard`) stops a test or a render that still tries, with the path.
- File and folder names given to an agent are data. They are passed in fields marked as such, never as free text.
  An agent's note is shown to the person as quoted, capped plain text, never as markup or a button.

## 6. Speed and size targets

| What | Target |
|---|---|
| First scan of the home folder and /Applications | about 1 s, warm, on a current Mac |
| Later scans | under 0.5 s, by replaying file-system events |
| Memory while scanning | under 50 MB for the app (not met with the Map on screen; see the next row) |
| Memory with the Map on screen | under 70 MB on an M1 Mac after a whole-volume scan (66 MB measured 2026-12-04); see `docs/PERFORMANCE.md` |
| Launch to the first Map frame from the saved Map | under 300 ms from process start on an M1 Mac (270 ms measured 2026-12-04; about 160 ms pass before the app's own code runs, so 100 ms is out of reach for an AppKit and SwiftUI app) |
| Download | at most 3.5 MB, and the app at most 11 MB on disk (the owner approved these budgets 2026-12-05 with the plan for new features; they replace "under 10 MB"). Every budget and its check: `scripts/budgets.tsv`, `docs/PERFORMANCE.md` "Budgets" |

The scanner reads directories in bulk with `getattrlistbulk` on one thread per core of the fastest kind, 4 to 8 (6 on an M5 Pro; see `docs/PERFORMANCE.md`).

## 7. The oort offer and what the app counts

- The offer of oort appears only next to a person's own files (the Overview's own-files line, and Largest and Old in
  its Details, 2026-12-07; before, the Files tab), with a true size. Nothing in Junk or Apps. No pop-up, badge, notification or countdown.
- As built (2026-12-05): the Overview shows one quiet line under the Map ("Your own files take the most room on this
  disk." and "Keep these ... in oort instead") when the person's own files are the largest part of the disk, counted
  below the Map's root as the disk picture's bands are (`OortOffer.ownFilesLine`). It is on the simple page, in the
  place the access line takes, and the access line wins when both have something to say. Pressing it opens the
  offer's pane as a state of the Overview (2026-12-07; before, in Files). Largest and Old show "Keep these ... in oort
  instead" beside "Hide details", and for a selection (2026-12-07; before, Files beside "Review"). Duplicates does
  not. Neither
  shows while a clean runs, while the first-launch choice is open, in a session that began with no saved Map (a
  first launch), or with the Settings switch off. `docs/shots/overview-offer-light.png`, `overview-no-offer-light.png`.
- The offer's pane (2026-12-07, the owner chose option B, "three marks", over the title with three sentences and a
  footnote): the title "Keep in oort", one figure with its words beside it, the Map lighting exactly the files of
  that amount and everything else as quiet "Other files" and "Smaller files" blocks, three marks with short labels
  ("Encrypted on this Mac", "Still in Finder", "oort clean stays free", from what oort's website says: files are
  encrypted on the Mac before they leave it, they stay in Finder, oort clean stays free whether oort is used or
  not), "Back", and one filled button "Learn about oort in your browser" ("Open oort" when oort is installed). No
  second headline, no paragraphs, no footnote.
- One number (2026-12-07): the amount an entry names, the pane's figure and what the Map lights are the same in every
  state (`FilesModel.offerSubject`). In Largest and Old it is the files the list shows, whose total is the headline
  (2026-12-07; before, beside "Review" the old files, zoomed into a folder its files, and in Details the list); for a
  selection, the selected files. From the Overview's line the pane shows the disk's Map
  with the person's own files lit (`OortOffer.ownFilesLit`), since that amount is the whole disk's.
- Lit means counted (2026-12-07): on a view's Map every file the figure counts is drawn in the files colour itself,
  whatever its kind (`FilesMap.offerTint`), and everything else, small files and folders with nothing lit included,
  is the quiet "Other files" block. Before, the lit files kept their kinds' tints, so an archive in the amount looked pale like
  what was not, and "Smaller files" looked lit while it was not counted. A test adds up the lit blocks in every
  state of the offer and finds the figure.
- No least amount: the offer shows for any true size above zero, under 1 GB too (as built; not decided by the owner).
- The owner's decision (2026-12-05): the cleaner helps first; the offer comes when it cannot. The Overview's line
  shows only when the person's own files are the largest part of the disk and little can be cleaned. "Little" means
  what can go (the ticked Junk total of the current read) is under 5 percent (suggested) of the used space
  (`OortOffer.littleJunkShare`). While the Junk read is not finished the line does not show. A nearly full Mac with
  a lot of junk shows the Clean button and no line: `docs/shots/overview-no-offer-junk-light.png`.
- The app counts three events with no identifier: the oort offer was shown, was pressed, led to a purchase. It says
  so in the app. It sends nothing else. As built (2026-12-04): the counts stay in the app's preferences on this Mac
  and are sent nowhere; Settings shows them. A purchase is not counted, because the app cannot see one.
- The menu bar part, when the person turned it on, shows at most one quiet band in its panel, under the Junk line
  ("Your own files take 412 GB. Keep them in oort"; a line at the foot of its menu until 2026-12-07), only when the
  app shows the Overview's own-files line, and hidden by the same switch. Never in the bar, never a badge or a
  notification (2026-12-05, `docs/MENU-BAR.md`). The app's saved file alone never shows it: the menu bar part's own
  reading of the disk must agree that the disk is nearly full and that little can be cleaned (2026-12-05, after a
  hostile review; the line is rarer than the app's). What a forged file can and cannot show is in `docs/MENU-BAR.md`.
- Settings has one switch that hides the offer everywhere, and shows the counts as plain words ("Shown 3 times,
  pressed once.") with "Set to zero".
- "Learn about oort in your browser" (named "Learn about oort" until 2026-12-07, when the owner chose option B)
  opens `https://oortdrive.com/?from=oortclean` in the default browser; "Open oort" opens oort when it is
  installed. Settings, About has "Open the source", which opens `https://github.com/matyasrathonyi/oort-clean` in the
  browser. Apart from the update check below, nothing else leaves the Mac.

### Updates

Chosen by the owner on 2026-12-09: "Sparkle, trimmed", with automatic checks "On by default". This replaces "the app
does not update itself" (Settings, About, until 2026-12-09). How it is built and published: `docs/RELEASE.md`,
"Updates".

- The updater is Sparkle 2 (2.10.1, pinned by commit in `project.yml`), trimmed to what a non-sandboxed English
  Apple silicon app uses (`scripts/trim-sparkle.sh`), with Sparkle's standard update window. Its MIT licence, with
  bsdiff's BSD notice, ships in the app (`LICENSE-Sparkle.txt`) and is named in Settings, About and the README.
- Fixed by the app, not by its preferences: the feed address is the one in `App/Updater.swift` (the updater's
  delegate returns it, and any address written into the app's preferences is removed at start), and the system
  profile is switched off at start with no key allowed in it. Sparkle would otherwise let a preference override both.
  A test build for a guest may ask another feed (`scripts/release-local.sh --test-feed`); it is compiled for that,
  and `scripts/check-release.sh` and `scripts/budgets.sh` refuse such a build as a release.
- What leaves the Mac: once a day while "Check for updates automatically" is on (Settings, About; on by default), and
  when the person chooses "Check for Updates…" or "Check now", the app asks `https://oortclean.com/appcast.xml` for
  the newest version. The request carries the Mac's address on the internet, as any web request does, the Mac's
  preferred languages (`Accept-Language`) and a user agent with the app's name and version and Sparkle's version
  (seen in a guest on 2026-12-09: `oort clean/0.1.0 Sparkle/2.10.1`). Sparkle's system profile is off, so nothing
  else about the Mac, and nothing about its disk or the person's files, is sent. When the person presses Install, the
  new version's DMG is downloaded from the address the feed names (the GitHub Release of its tag: github.com, which
  hands the download to GitHub's own file host, release-assets.githubusercontent.com, seen 2026-12-09), with the same
  headers. Nothing is downloaded or installed without that press (`SUAllowsAutomaticUpdates` and
  `SUAutomaticallyUpdate` are off).
- The privacy sentence, word for word the same under the switch in Settings (`Updates.promise`) and on the website:
  "oort clean asks oortclean.com once a day whether a new version is out. The request carries the app's version and
  your Mac's languages and internet address, nothing about your files. A new version downloads from GitHub only when
  you press Install. You can turn this off in Settings."
- Trust: the feed and every DMG it names are signed with the owner's EdDSA key and checked against the public key in
  the app before anything is unpacked (`SURequireSignedFeed`, `SUVerifyUpdateBeforeExtraction`); the DMG is also
  Developer ID signed and notarised, so Gatekeeper checks it as it checks the first download.
- No new prompt: `SUEnableAutomaticChecks` is set, so Sparkle never asks whether to check automatically. Replacing the
  app needs no administrator's password when the person can write to the folder the app is in; otherwise macOS asks
  for one, at the person's press.
- Budgets with it (2026-12-09, `scripts/budgets.tsv`): the download limit stays 3,500,000 bytes, because the DMG is
  compressed with LZMA since that day (the owner had agreed to 3,850,000 for Sparkle; LZMA made it unneeded);
  executables from 1 to 4 (the app, Sparkle's framework, its Autoupdate and Updater.app), and the network lines now
  say that the update check is Sparkle's, in its own framework; oort clean's own code still names no URL session,
  socket or web view.

## 8. Permissions

### The first open: the card that explains Full Disk Access

Decided by the owner on 2026-12-04, replacing the earlier rule that the first scan runs with no permission and that
Full Disk Access is offered only from the band it would unlock. The owner's words: "i think full disk acces makes
sense so the user doesnt get the popups asking for folders", and for people who distrust it, "then we offer them a
choice full disk acces explained simply if they dont then its ok during the first scan we ask all folder requests".

Changed by the owner on 2026-12-09 ("yes i want explainers we dont need a full on onboarding maybe just a popup for
the full disk acces"). From three rendered options he chose "A, card over the app" and "Yes, full access filled".
Two rules of 2026-12-04 are replaced: the choice was a screen of its own in place of the app, and its two choices had
equal weight with neither button filled. Folder by folder stays.

- At the first open, before the first scan, a card over the app explains Full Disk Access (`AccessCard` in
  `AccessView.swift`). The app shows under a veil, with the free space as its figure, and takes no click, no key and
  no VoiceOver focus while the card is up. It is not a tour: one card, no pages.
- The card says why: macOS keeps Documents, Mail, the Trash and more closed to apps, and Full Disk Access opens
  them, so the scan covers the whole disk. It names the permission as macOS names it. Then three things that stay
  true: nothing about the person's files leaves the Mac, nothing is removed until the person presses a button, and
  it can be turned off at any time in System Settings. The first is worded about the person's files so that it holds
  whatever the app itself asks the network for (section 7 says what that is).
- "Allow full access" is the card's one filled button and Return presses it. "Ask me folder by folder" is the quiet
  one. At the first open one of the two is the way in: Escape does not close the card.
- "Allow full access" opens System Settings at Full Disk Access and turns the card into its waiting state: the title
  "Turn on oort clean", one sentence that says what to do, and a picture of the list with oort clean's row, its icon
  and its switch on (2026-12-07, replacing two numbered steps; VoiceOver reads "In the list, find oort clean and turn
  its switch on."). The card looks for access every second and when the app is active again, and closes by itself
  the moment it appears. If it has not appeared after 12 s, or the person comes back without it, the waiting line
  becomes the sentence "macOS may need oort clean to open again." and "Open again" appears, the card's one filled
  button. "Back" (Escape) returns to the two choices.
- "Ask me folder by folder" has one line over the buttons that says how many questions macOS will ask and for what
  ("Or let macOS ask three times: Desktop, Documents and Downloads."). The questions for Desktop, Documents and
  Downloads come one after another at the start of the first scan, not scattered later; meanwhile the Map draws what
  it can, and the folders macOS allowed are read when the questions are done.
- A refused folder is never asked again by the app. It is named under the Map as not looked at, and the card offers
  to allow it in System Settings (Files and Folders), since macOS asks only once.
- Photos and Music libraries, and removable or network volumes, are not asked about at launch or during the scan.
  Largest, Old and Duplicates never enter them (section 2), so they are never asked.
- Nothing blocks the app. With every request refused, it works on what it may read; the part it cannot see is the
  hatched block, with one sentence under the Map and "See more", which brings the card back. Opened again, the card
  has "Not now" (Escape), which closes it with nothing changed.
- The choice can be changed later in Settings. The real state is read at every launch, never taken from a saved
  flag: Full Disk Access by opening a file only it opens (no prompt), and each folder macOS allowed before by opening
  it once more (no prompt, since macOS remembers its answer). A refused folder and a folder never asked are not
  opened at launch. The choice is recorded as full only once macOS really gave it.

Observed in a test guest on macOS 27.2, 2026-12-04, with the released build of that day, which had the choice as a
screen of its own (`docs/shots/guest-first-*.png`). The card of 2026-12-09 is not checked in a guest yet:

- Folder by folder: exactly three macOS questions, one after another, for Desktop, Documents and Downloads, while the
  Map drew what it could and the line under it named the folder being asked about. Documents was refused; when the
  questions were done the Map read Downloads and the hatched block went from 6.89 GB to 3.61 GB, with the line
  "Documents and the hatched part are not looked at." A relaunch raised no question.
- Full access: System Settings opened at Full Disk Access with oort clean already in the list, its switch off. Turning
  it on asked for an administrator's password (macOS's own sheet), then macOS offered "Quit & Reopen" or "Later". The
  waiting screen had already moved on by itself; after "Later" the hatched block was 1.92 GB, no folder question
  came, and a relaunch went straight to the Overview.

### What the scans enter

- Without Full Disk Access the scans do not enter the folders macOS guards with a prompt or with Full Disk Access
  (`ProtectedPlaces` in the core): Desktop, Documents, Downloads, iCloud Drive, File Provider folders, the photo and
  media libraries, the Trash, and app data. The exception is each of Desktop, Documents and Downloads that macOS
  allowed folder by folder (`ProtectedPlaces.askable`). The rest are named in the Full Disk Access band, and a rule
  that looks in one of them (old installers in Downloads, the Trash) says it needs Full Disk Access. Decided
  2026-12-04, after a test guest showed prompts for Documents, Downloads and the Apple Music library from a scan of
  the whole volume.
- No rule scan enters the places of Photos, Music and TV (`ProtectedPlaces.media`) or a library package
  (`*.photoslibrary` and the like), with or without Full Disk Access, and the Overview's scan enters them only with
  Full Disk Access. Whether Full Disk Access covers their own prompts is not confirmed. A test fails when any scan or
  rule opens a protected place it should not (`ProtectedPlacesTests`).
- Nothing at file level is read until the person opens Largest, Old or Duplicates (below).
- Apps (decided 2026-12-04): listing apps and their parts raises no prompt. Without Full Disk Access, other apps'
  containers and group containers are not opened (macOS 27 denies them by default without asking), and the tab says
  what it could not see, with the Full Disk Access offer in its Details only. macOS's App Management protection can
  refuse to let one app move another; the app checks before it offers an app and names the setting. Moving an app
  that has a system extension is not offered: Finder turns the extension off and macOS asks for the password there.
- Largest, Old and Duplicates (rewritten 2026-12-07, when the owner chose to merge Files into the Overview; it
  replaces choosing Desktop, Documents or Downloads through the open panel and its security-scoped bookmark): launch
  and every view raise no prompt. A folder macOS guards is read only with Full Disk Access or when macOS allowed it
  folder by folder; otherwise it is not opened, not probed, and named as not looked at. Listing the home folder's
  names to find its folders raises no prompt.

### Known limits and watch items

- Watch, not decided: macOS 27.3 may bring Full Disk Access per folder (not confirmed). If it does, the
  folder-by-folder choice may move onto it. Who it affects: every person who picks a choice. Close by: before testers
  (suggested).
- A folder macOS allowed is opened once at each launch to see whether access was taken back. If its record in macOS
  was reset (with `tccutil`, not with the switch in System Settings), that open makes macOS ask again. Close by:
  after release (suggested).
- The menu bar part after the app is replaced (seen 2026-12-05 in a guest on macOS 27.2, ad-hoc signed copies): with
  "Show in the menu bar" on, a new copy of the app over the old one leaves the menu bar part not starting. macOS keeps
  the login item's record from the old copy and refuses the new one ("Launch Constraint Violation"). Settings then
  says "Not running now." and "Start again" registers it afresh, once more by itself about 12 s later, which starts
  it. Since 2026-12-07 the app's launch registers it afresh once by itself (`docs/MENU-BAR.md`, "After an update");
  when macOS refuses that one try, Settings shows the refusal. Seen 2026-12-09 in a guest with a Developer ID
  signed, notarised update through Sparkle (0.1.0 to 0.1.1): the menu bar part was running again from the new
  bundle right after the relaunch, with no refusal (`docs/RELEASE.md`, "Updates"). Not checked yet: the ad-hoc case
  with the launch step in place. Who it affects: a person who updates an ad-hoc copy with the switch on. Close by:
  after release (suggested).
- macOS keeps a disabled record of the menu bar part after the switch is turned off: Login Items lists "oort clean,
  Not running in background" until the app is removed. Nothing runs. Close by: after release (suggested).
- The waiting card's relaunch offer comes after 12 s or when the app is active again. In a test guest on macOS 27.2
  the running app saw Full Disk Access at once and its scan read with it, although macOS's own sheet said it "will
  not have full disk access until it is quit" (the guest steps are below). On other macOS versions this is not
  confirmed, hence the offer.
- Tune up's administrator dialog (2026-12-05): it has no time limit and stays up until the person answers or the
  app ends. Quitting or killing the app closes it (seen in a guest), so a crash leaves nothing to approve. Two copies
  of the app (`open -n`, or the Dev build beside the release) can each raise one, because "one task at a time" holds
  per process. Who it affects: a person who leaves the dialog up, or runs two copies. Close by: after release
  (suggested).
- The app's icon has only its default tile (2026-12-07): no dark, tinted or clear variant and no Icon Composer
  file. With a dark or tinted icon style macOS derives its own version from the light tile; how that looks is not
  checked. Who it affects: a person who uses a dark, tinted or clear icon style. Close by: after release
  (suggested). `icons/README.md`, "The app's icon".
- The administrator dialog's own words come from macOS: it names the app only by its process name and never shows
  the command, and with an ad-hoc signature it says Apple could not verify the app. Not checked with the notarised
  build. Who it affects: everyone who presses one of the three tasks. Close by: before testers (suggested), with a
  notarised build in a guest.

## 9. Settings

Built 2026-12-05 (the owner: "lets add normal settings same place as in oort same style i want you to add control
for the users"). Settings is a place in the sidebar, at its foot below the three tabs, not a window of its own. Its
row, Command-comma and the app menu's "Settings…" open it; Escape, View > Back or a press on a tab leaves it, and the
tab under it stays as it was. How it looks: `docs/DESIGN.md` section 10.

- Every choice applies at once and is kept in the app's own preferences on this Mac. Each preference has one
  definition (its key, its default and its type) in `Prefs` (`Sources/OortCleanCore/Support/Preferences.swift`). A
  stored value that is missing, of another type, out of range or not one of the choices reads as the default.
  Storing the default removes the key. Each section that holds a choice has "Reset to defaults".
- The tests, the renders and the Dev build's dummy mode keep preferences in memory (`PreferenceStore.memory`), never
  in the real ones (section 5).
- No preference weakens a safety rule of section 3: none turns off the review of a person's own files, the deny list,
  the last-copy guard of duplicates or the identity check at removal. The removal code reads no preference, and a
  test fails if it does (`SettingsEffectTests`); a new preference changes the test's list, this table and Settings
  together.
- The command-line tool and `oortclean mcp` read the released app's preferences where their output depends on them,
  and never write them: Junk's ticks by default (`junk`, `plan`, the `junk` tool), the least size of a duplicate
  (`duplicates` without `--min-mb`, the `duplicates` tool), and the agents' switch (`oortclean mcp`). The Dev build's
  are read with `--dev` by `oortclean mcp` only.

| Section | Preference | Key | Default |
|---|---|---|---|
| Cleaning | Keep removed things for 7 days (rule 8). On, it also shows what is held from every tab and "Free now" | `OortCleanKeepRemoved` | off |
| Cleaning | Ask before every clean: Junk's and the Overview's Clean show the exact list first, where it was pressed | `OortCleanAskBeforeClean` | off |
| Cleaning | What Junk ticks by default: one tick per rule of `rules.json`, grouped as the rules group them. Stored only where it differs from the rule's own default. A change ticks or unticks that rule's items of the current read at once; other ticks stay. A blocked or cautioned item is never ticked by default either way. Old installers in Downloads, the person's own files and browser history are never ticked by default, whatever is stored, and the row says why (promise 3) | `OortCleanJunkTicks` | each rule's `tickedByDefault` |
| Never touch | The keep list and the skip list (rule 11): Add through the open panel, drop files and folders from the Finder on the list (the skip list takes folders only), or "Never Touch This" in the menu of any row with a path (Junk, the review list, an app's parts, leftovers, duplicates, the Largest and Old lists) | `OortCleanPersonalLists` | empty |
| Access | No preference: the real state of Full Disk Access and of Desktop, Documents and Downloads, read at every launch (section 8), each a row with a check where it is allowed and its state in words where not, with "Change", "Open System Settings" and "Allow in System Settings" | | |
| Your files (named "Files" until 2026-12-07) | Large files from (named "Large means" until 2026-12-07): the Largest list shows files of this size and more (1 MB, 10 MB, 100 MB, 1 GB). The Map is not changed | `OortCleanLargeMinMB` | 1 MB |
| Your files | Old means: 6 months, a year, 2 years. The Old view's segments change the same preference, when the window has the room for them | `OortCleanOldAfterDays` | a year |
| Your files | Duplicates from: copies smaller than this are not compared (1 MB, 10 MB, 100 MB, 1 GB). Open Duplicates compares again at once | `OortCleanDuplicatesMinMB` | 1 MB |
| Your files | List hidden files: a name with a leading dot, or inside such a folder, below the folder read. Off, they are left out of the lists and their figures; the Map shows their space either way | `OortCleanListHidden` | on |
| Scanning | Scan when oort clean opens (named "Scan when the app opens" until 2026-12-07). Off: nothing is read until the person presses Scan; the last scan's result shows with its age, and with nothing saved the state before a scan (section 2, Overview). On: the disk is read at launch as before 2026-12-07 | `OortCleanScanAtOpen` | off (the owner, 2026-12-07; on before) |
| Scanning | Keep the Map for an instant launch. Off: nothing is saved or read back from that moment, and the saved Map is deleted | `OortCleanKeepSavedMap` | on |
| Scanning | "Scan again" (the Overview, Junk and Apps read afresh) and "Forget what was scanned" (deletes the saved Map, Junk's saved read and the saved read of the person's own folders, in the app's own folder only) | | |
| Appearance | Look: system, light or dark, for this app's windows only (`NSApp.appearance`). Reduce Motion follows the system's switch; the app has no switch of its own for it | `OortCleanAppearance` | system |
| Agents | Answer agents on this Mac. Off: `oortclean mcp` answers every tool that the person turned it off, and reads nothing. The section also shows what the server is, the one line for Claude Code and for Codex with a Copy button, and where the skills are | `OortCleanAgentsAnswer` | on |
| Menu bar | Show in the menu bar: registers the menu bar part as a login item, which starts it now and at every login; off tells it to quit and unregisters it (`docs/MENU-BAR.md`). Settings says when macOS reports it turned off in Login Items | `OortCleanMenuBar` | off |
| Menu bar | Show the free space beside the icon: checked once a minute, the text set only when it changes | `OortCleanMenuBarFreeSpace` | off |
| Menu bar | Remind me when the disk is nearly full: the menu bar part (with or without its icon) posts one notification when the free space falls below the threshold, and none again until it is back 2 GB above it. Its buttons open the app at Junk, or at Junk ready ("Clean junk", 2026-12-05); neither cleans, only the person's press in the window does. macOS asks for notifications only after this is turned on (`docs/MENU-BAR.md`) | `OortCleanLowDiskReminder` | off |
| Menu bar | Nearly full below (named "Nearly full means" until 2026-12-07): less free space than 5, 10, 20 or 50 GB (10 GB decided by the builder 2026-12-05, revertible; parked for the owner) | `OortCleanLowDiskGB` | 10 GB |
| oort | Show the offer of oort next to your own files (section 7). The counts as plain words, with "Set to zero" | `OortCleanShowOortOffer` | on |
| About | Check for updates automatically: Sparkle asks the feed once a day (section 7, "Updates"); "Check now" asks at once and shows when it last asked. Also, with no preference: version and build, the licence (GPL-3.0 or later), the updater's (Sparkle, MIT License) and the font's (SIL Open Font License 1.1), "Open the source", "Check" the signature of this copy (who signed it and whether a notarisation ticket is there, read on this Mac with no network). The Dev build has no updater and says "This copy does not update itself" | `SUEnableAutomaticChecks` (Sparkle's own) | on |

How the page says it (2026-12-07, presentation only, no default or meaning changed): each setting is one row with
its control; a short clause under it only where it carries a promise or a caution. The keep and skip lists show their
entries as rows with a remove button, and end in a drop well that adds through the open panel (`docs/DESIGN.md`
section 10).

Decided by the builder on 2026-12-05, revertible: the defaults keep the app as it was (1 MB, a year, 1 MB, hidden
files listed, scan at launch, saved Map kept). Scan at launch is off by default since 2026-12-07 (the owner). Parked for the owner: whether hidden files should be off by default.

## 10. What the app keeps on this Mac

Written 2026-12-07. Everything is in the app's own folder, `~/Library/Application Support/oort clean` (the Dev build:
`oort clean Dev`, `docs/DEV.md`), readable by this user only, or in its preferences. Nothing of it is sent anywhere.

| What | Where | Holds |
|---|---|---|
| Preferences | the app's preferences, `com.oortdrive.clean` | the choices of section 9, the keep and skip lists, the offer's counts |
| The saved Map and reads | `Index/` | the last scan of the disk, with the names of its folders; Junk's last read, with the paths of what its rules found and their sizes (`junk-read.json`, since 2026-12-07, shown at launch with its age, never cleaned from; not kept with "Keep the Map for an instant launch" off); the read of the folders of the person's own files that Largest, Old and Duplicates made, with the names of their files (`files.ocfiles`) |
| The holding folder | `Held/` | what a clean holds, with each clean's receipt (rule 8); empty when nothing is held |
| The agents' share | `Agents/read-folders.json` | the folders Largest, Old and Duplicates read, for `oortclean mcp` (named `chosen-folders.json`, with the folders chosen in Files, until 2026-12-07) |
| When tools' own cleanups ran | `tool-runs.json` | per Junk rule, when its tool's own cleanup last ran and exited 0, and its folder's size after; it keeps a tool unticked until it is due (section 2, Junk; since 2026-12-09). "Forget what was scanned" keeps it |
| The menu bar part's summary | `menu-summary.json` | what Junk's ticks would free and the own files' bytes for the offer, only while the menu bar part is on (`docs/MENU-BAR.md`) |
| The journal of cleans | `Journal/` | one record per clean, free, put-back and Tune up task, below |

### The journal of cleans

Added 2026-12-07, after a real clean that nobody could later say had gone well: the engine wrote nothing about it,
and its receipt is deleted when nothing stays held. The removal engine and Tune up write the journal while they work
(`CleanJournal.swift`), one line at a time, so a process that is killed or crashes midway still leaves what it did.

- What it holds, per run: the start and end time, the app, its version and the commit it was built from
  (`OortCleanCommit` in the Info.plist, set by the build scripts), the operation (`clean`, `putBack`, `free`,
  `tune-up`), what started it (`junk` for Junk and the Overview's Clean, `files` for the person's own files, a name
  kept from the Files tab so older journals read the same, `apps`, `tune-up` with the task),
  the free space before and after, and every item: its rule, **its path**, its size, its outcome (freed, held, put
  back, skipped, failed) with the reasons for a skip or a failure; every command with its arguments and exit status;
  the totals per rule. A run with no end line stopped midway; the last line of each item says what was done.
- It holds the paths of removed files and folders, and of the person's own files removed from Largest, Old, Duplicates or a block's menu. They stay on this
  Mac. An item on the keep or skip list (rule 11) is written without its path and without the entry that kept it.
  A path the app never read cannot reach it: the journal writes only what a clean's plan named.
- Dry runs are not written. A try at a delete that could not finish, which changed nothing on the disk, is not written
  (rule 8). The Dev build's dummy mode writes nothing: it never uses the removal engine, and a test
  fails if its code names the journal.
- Bounds (decided by the builder 2026-12-07, revertible): JSON lines in `Journal/journal.jsonl`. When a run starts
  and the file holds 1 MB or more, it is set aside as `journal-<time>.jsonl`. Set-aside files are deleted oldest
  first while all the files hold more than 10 MB, and when they were last changed more than 180 days ago. The
  current file is never deleted, so the last run is always there. One run lists at most 20,000 items; past that its
  items are counted in the totals and not listed.
- One line in the unified log per run, with counts and bytes per outcome and per rule and no path: subsystem
  `com.oortdrive.clean`, category `clean`
  (`log show --last 1d --predicate 'subsystem == "com.oortdrive.clean" AND category == "clean"'`).
- Reading it: open the file, or ask an agent through `oortclean mcp`'s `journal` tool (`docs/MCP.md`). The app's
  window shows nothing new; what it shows after a clean is unchanged.
- If the journal cannot be written (its folder is a link, or the disk is full), the clean still runs, without a
  record.
- Seen in a test guest on 2026-12-07 with the released build: a Junk clean with items freed, skipped (changed after
  the read) and failed (a locked folder), a clean that held (the Settings switch on), and the app killed (`kill -9`)
  two seconds into a clean of 3,000 folders. After the kill the journal and the clean's receipt listed the same 167
  held items, and `journal` said the run did not finish. The one item being moved at the moment of the kill was then
  in the holding folder and in neither; since 2026-12-07 the receipt names an item before it moves (rule 8), so that
  item is listed, can be put back and is freed with its clean. The journal can still lack the line of that one item,
  because it writes an item's line once its outcome is known; the run has no end line, and the receipt is the record
  of what is held.

An example run, with made-up paths:

```json
{"app":"com.oortdrive.clean","at":"2026-12-07T10:00:00.120Z","build":"cc3f027a1b2c","freeBefore":9123456000,"mode":"real","operation":"clean","origin":"junk","plannedCommands":0,"plannedItems":2,"run":"20261207T100000Z-1a2b3c4d","type":"start","v":1,"version":"1.0.0 (30)"}
{"at":"2026-12-07T10:00:00.410Z","bytes":524288000,"i":0,"outcome":"held","path":"/Users/you/Library/Caches/com.example.editor","rule":"user-caches","run":"20261207T100000Z-1a2b3c4d","type":"item","v":1}
{"at":"2026-12-07T10:00:00.415Z","bytes":2048,"i":1,"outcome":"skipped","path":"/Users/you/Library/Caches/com.example.player","reasons":[{"code":"ownerRunning","data":["com.example.player"],"text":"Must be closed first."}],"rule":"user-caches","run":"20261207T100000Z-1a2b3c4d","type":"item","v":1}
{"at":"2026-12-07T10:00:00.900Z","i":0,"outcome":"freed","run":"20261207T100000Z-1a2b3c4d","type":"item","v":1}
{"at":"2026-12-07T10:00:00.910Z","freeAfter":9647744000,"run":"20261207T100000Z-1a2b3c4d","totals":{"user-caches":{"freed":{"bytes":524288000,"items":1},"skipped":{"bytes":2048,"items":1}}},"type":"end","v":1}
```

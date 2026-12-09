# The menu bar part

Built 2026-12-05 (the owner chose "a small login item"). Off by default. When the person turns on "Show in the menu
bar" in Settings, a small separate app, `oort clean Menu.app`, shows an icon in the menu bar. A click on it opens a
panel oort clean draws itself, with the readings drawn and the actions as buttons (below, "The panel"). The app
itself is unchanged: it still quits with its window.

## What it is

- A login item in the app's `Contents/Library/LoginItems`, registered with `SMAppService.loginItem(identifier:)` only
  from Settings' switch (`Sources/OortCleanUI/Model/MenuAgentControl.swift`, the one file allowed to name the API in
  `scripts/budgets.tsv`). Turning the switch off tells it to quit and unregisters it. Nothing is asked before the
  switch is turned on (SPEC section 3, rule 9). At the app's launch, only while a switch is on, the app makes sure
  the menu bar part is this build ("After an update", below).
- macOS lists it under oort clean in System Settings, General, Login Items. If the person turns it off there,
  Settings says so and offers "Open Login Items".
- An accessory app (`LSUIElement`): no Dock icon, no window, one status item and its panel in a popover. Until
  2026-12-07 it was an `NSMenu`; the panel replaced it (below). AppKit, Foundation, Core Graphics and its own modules
  `OortCleanMenu` (the readings, no AppKit) and `OortCleanMenuPanel` (the panel's drawing) only: no SwiftUI, no scan
  engine, no rules (`scripts/budgets.sh` checks the binary; `Tests/OortCleanMenuTests` checks the sources).
- Its bundle id is the app's with `.menu` (`com.oortdrive.clean.menu`; the Dev build's is
  `com.oortdrive.clean.dev.menu`). It reads the app's names from the app bundle it sits in, so the Dev build's part
  reads the Dev build's preferences and opens the Dev build.

## What it shows

| Line | Read with | When |
|---|---|---|
| Free space, of the total | `statfs` on the home folder's volume: the figure the Overview shows | panel open: every second; closed, with the figure in the bar: once a minute |
| Memory in use, of the total, and memory pressure | `host_statistics64(HOST_VM_INFO64)`: app memory, wired and compressed, as Activity Monitor adds it up; pressure from `kern.memorystatus_vm_pressure_level` once, then by the dispatch memory pressure event | panel open: every second |
| CPU in use, and "running hot" or "slowed by heat" when macOS says so | `host_statistics(HOST_CPU_LOAD_INFO)` between two readings; `ProcessInfo.thermalState` (no degrees: they need private calls) | panel open: every second, from the second reading |
| Battery: percent, and charging, on power or on battery | `IOPSCopyPowerSourcesInfo`; the row is hidden on a Mac with no battery | panel open: every second |
| Network: bytes in and out per second | `getifaddrs` counters of every interface but loopback; it opens no connection | panel open: every second, from the second reading |

Then, from the app's last look (`menu-summary.json`, below): "Junk: 3.2 GB can go, 2 hours ago", with the
age of the app's read in the words the app uses for it (`ScanAge.ago`; 2026-12-07, since the app scans only when the person
asks, so its last read may be old), which opens the app at Junk,
and "Open oort clean". At the foot, "Settings" opens the app's Settings and "Quit" quits until the next login.

The readings are drawn, not items to press. Every action uses the app's link (`AppLink`:
`oortclean://junk`, `oortclean://overview`, `oortclean://files` (the Overview's Details at a view), `oortclean://settings`), which only brings the
window forward at a place. The menu bar part never cleans: only a person, in the app's own window, runs a clean
(SPEC section 5).

The bar shows an icon only. "Show the free space beside the icon", a second switch, adds the free space as text
("118 GB": whole GB from 10 GB, one decimal below). It is read once a minute and the text is set only when it
changes: setting a status item's title costs about 50 times what the readings cost, even when the text is the same.

## The panel

Written 2026-12-07 (the owner: "we should use a custom not native illustrated menu similar to oort drive"). It replaces
the `NSMenu` of rows of plain text that the menu bar part showed from 2026-12-05. Same content: nothing added, nothing
lost. Drawn in the look of oort's own menu bar popover: tonal boxes 8 pt from the popover's edge and from each other,
their corners 12 pt (the popover's 20 less the 8), 12 pt inside a box, figures in tabular digits
(`Sources/OortCleanMenuPanel`).

- An `NSPopover` (`behavior = .transient`), as oort's: it opens under the status item on a click, with the system's
  material, corner, shadow and arrow, and closes on a click outside, on Escape and when an action is pressed. A
  borderless panel was not chosen: it would have to draw the popover's material and arrow and watch clicks outside
  by hand, to end up looking like this one. The status item is highlighted while it is open; a second click on it
  closes it. The popover and its view are made at the first open and kept.
- From the top: the disk, as the pie of the app's icon: the part in use in the accent (`Palette.press`), the free
  slice at the lower right in the icon's light tone, kept in place a 4 pt gap from the rest, every tip and the
  slice's corner rounded at 2.5 pt and the notch's corner concentric with it. The slice is the real free share, held
  between 8 % and 92 % so a nearly full or nearly empty disk still draws two whole pieces (chosen from renders at 2,
  12, 50, 88 and 98 % free, 2026-12-07). With "118 GB free" in Funnel Display and "of 994 GB" under it. Then one box of readings, a row each: memory, CPU, battery (only with a
  battery) and network, each with its mark from the oort icon set (`memory`, `chip`, `battery`, `network`). Memory,
  CPU and battery are a share of a whole and draw it as a ring round their mark, in the bars' blue; the network has
  no whole and no ring. Each figure is text beside its drawing; the pressure, the heat words and the battery's state
  are at the row's end, the network's out figure too. Then the Junk line, a band with the `clean` mark and an arrow:
  the panel's one filled button (`Palette.press`) when the app's last look found something to free, a quiet box
  otherwise ("Look for junk", "Junk: nothing to clean, 2 hours ago"). The offer of oort, when it shows, is a quiet band under it.
  At the foot three quiet buttons: "Open oort clean", "Settings", "Quit". The arrow says that a band opens
  something, so no words end in an ellipsis.
- No text explains the panel, no divider line, no gradient. Readings take no pointer and draw no hover; actions show
  hover (brighter; a white button lifts with a soft shadow), press (a little darker) and the keyboard's focus (a
  2 pt ring in the press colour, concentric).
- Nothing moves because a figure changed: every piece has a fixed place, the figures use tabular digits, and the
  panel's height changes only with its shape (a battery, the offer). The longest figures (1.02 TB of 2 TB, 100 %,
  999.9 MB/s, pressure critical, slowed by heat) fit at 1x.
- Light and dark from the popover's appearance. Increase contrast: secondary text in the text colour and an edge on
  every box, ring and pie part. Reduce motion: the popover opens and closes without its animation.
- VoiceOver reads each reading as text with its name ("Free space", "Memory", "CPU", "Battery", "Network") and the
  menu's own line as its value, and each action as a button with its words. Keyboard: the panel takes the keyboard
  when it opens (the menu bar part is active while it is open and gives the keyboard back when it closes). Tab,
  Shift-Tab and the arrow keys move between the actions, Return or Space presses the focused one (with none focused,
  Return presses the filled Junk button), Escape closes, Command-comma opens Settings and Command-Q quits.
- Opening draws at once from what is known: the disk, memory, pressure and battery are read before the first frame
  (one cheap call each), the app's last look is read from its file, and CPU and network, which need two readings a
  second apart, show their last figures from the previous open until the first new reading a second later. Only the
  first open after a login shows "Reading…" there for that second. Decided by the builder 2026-12-07, revertible.
- The marks are the set's own drawings (`icons/src/`), copied by the generator into the menu bar part's module as
  `MenuMark`: `arrow-right`, `battery`, `chip`, `clean`, `memory`, `network`, and nothing else. `memory`, `battery`
  and `network` were drawn for it on 2026-12-07; `arrow-right` is the set's.
- The disk's figure is in Funnel Display, registered from the app's own bundle when the panel is first made, so the
  menu bar part carries no font. When the font cannot be found it is the system face in bold.
- The menu bar glyph is unchanged: `menubar-clean`, a template image, in every state of the item.
- Renders: `oortclean-shots <folder> --menu-panel-only` draws the panel off screen with sample readings, light and
  dark, at 1x and 2x: a Mac and a laptop, with something to free, nothing, Junk not yet read, the longest figures,
  the first open, the offer, Increase contrast, hover and keyboard focus.

## The low-disk reminder

"Remind me when the disk is nearly full" (off by default) runs the same menu bar part, with its icon only if "Show in
the menu bar" is on too. The menu bar part is registered while either switch is on and unregistered when both are
off.

- It compares the free space (the same `statfs` figure) with the threshold, 10 GB unless the person picks 5, 20 or
  50 GB in Settings. It checks at every reading it makes anyway (once a minute with the figure in the bar, every
  second with the panel open) and at least once an hour.
- One notification per fall: "Your disk is nearly full" and "8.2 GB free. Open Junk in oort clean to see what can
  go.", with two buttons, "Open Junk" and "Clean junk". Then none again until the free space is back 2 GB above the threshold and
  falls again. Whether this fall was told is kept in the menu bar part's own preferences
  (`com.oortdrive.clean.menu`, `LowDiskTold`), so a log out and in does not tell again.
- "Open Junk" and a press on the notification open the app at Junk. "Clean junk" (added 2026-12-05) opens Junk ready
  (`oortclean://junk-ready`): its top layer, the sentence "Your disk is nearly full. Only what rebuilds by itself is
  ticked. Press Clean to free it.", and browser history unticked if the person had ticked it. The Clean button does
  not take keyboard focus. Nothing is cleaned until the person presses Clean in the window (SPEC section 5). A press never posts
  another notification and never changes the fall that was told (`ReminderAction`), so there is still one
  notification per fall. A notification is never an offer of oort.
- Why the press does not clean by itself (decided by the builder 2026-12-05, revertible): the press reaches the menu
  bar part, which can hand it to the app only through a channel such as the app's link, a distributed notice, an
  Apple Event or a file, and any app on the Mac can use each of those, a link even any web page. A check of the
  sender's code signature on an XPC channel could narrow that to the menu bar part, but the builds are ad-hoc signed
  today, so there is no team to check, and it would add a listener. So the link only brings the window forward, as
  every other link. What a forged `junk-ready` link can do: bring the window forward at Junk with history unticked
  and the sentence shown. It gives the Clean button no keyboard focus, so no key press that follows a link starts a
  clean (decided 2026-12-05, replacing the focus PR 57 gave it). Every link, this one and the tab links, first closes
  any review, and an Apps background item's page, that the person left open on any tab, since their buttons take
  Return (2026-12-05); a running clean is left alone.
- macOS asks whether "oort clean Menu" may send notifications once, when the reminder is turned on, and never
  before. `UNUserNotificationCenter` is named only in `Sources/OortCleanMenuApp/Reminder.swift`, which the menu bar
  part makes only while the switch is on (`scripts/budgets.tsv`, `allow-source`). The app's own binary still links
  no notification framework.

## Polling

- Panel closed, icon only: no timer at all. The process sleeps until the panel opens, a switch changes or memory
  pressure changes.
- Panel closed, free space in the bar: one `statfs` a minute (10 s timer tolerance), nothing else.
- Panel closed, icon only or no icon, with the reminder on: one `statfs` an hour (5 min tolerance).
- Panel open: every reading once a second, on a timer in the common run loop modes so it goes on while the pointer
  presses in the panel. CPU and network start again from the moment the panel opens, so a figure is never an average
  over the time it was closed. Only the parts of the panel whose figures changed are drawn again.

## What the app saves for it

While "Show in the menu bar" is on, the app saves `menu-summary.json` in its own folder under Application Support:
when it saved, what Junk's ticks would free at its last finished read and when that read was made (`scannedAt`, since
2026-12-07; a read shown from an earlier run keeps its own time), and the bytes of the person's own files when the app
shows the offer of oort. It is written when those figures change after a finished Junk read with no clean
running, and once when the switch is turned on, readable by this user only. It is deleted when the switch is turned
off and by "Forget what was scanned". The menu bar part reads it when the panel opens, from the opened file itself:
not through a link, a regular file of this user, at most 4 KB (`MenuFile`).

Any process of this user can write that file, and nothing can keep a same-user process out. So the menu bar part
bounds what a written file can show, with its own reading of the disk (decided 2026-12-05 after a hostile review):
the summary is not shown when its time is in the future or its read more than 7 days old (suggested), or when a figure is
below zero or above the space in use. What stays possible: a forged figure that passes those checks, for example a
Junk total the app never read, shown until the app writes the file again. Junk's figure only opens the app, which
reads Junk again before any clean.

## The offer of oort

At most one quiet band under the Junk line, "Your own files take 412 GB. Keep them in oort", and only when the
app itself shows the Overview's own-files line (SPEC section 7: the person's own files are the largest part of the
disk and little can be cleaned). The file alone never shows it: the menu bar part's own reading must agree that the
disk is nearly full (less free space than the reminder's threshold, 10 GB by default) and that little can be cleaned
(Junk's figure under 5 percent of the space in use it reads itself). Decided 2026-12-05 after a hostile review; it
makes the line rarer than the app's. The Settings switch that hides the offer hides it here too. It opens the app at
Files. Never a badge, never a notification, never in the bar.

## Switches

Settings, "Menu bar" (SPEC section 9): "Show in the menu bar" (`OortCleanMenuBar`, off) and "Show the free space
beside the icon" (`OortCleanMenuBarFreeSpace`, off). The app posts a distributed notification named after its bundle
id (`com.oortdrive.clean.menu-changed`, carrying nothing) when one changes, and the running menu bar part reads the
switches again. It reads the app's preferences and never writes them.

## Seen in a guest (2026-12-05, macOS 27.2)

Turned on from Settings: the login item started at once, the icon appeared and macOS showed its own "App Background
Activity" banner for oort clean; Login Items listed "oort clean, Running in background". After a log out and in the
icon was back. Turned off: the icon went, launchd had no job left, and Login Items showed "Not running in
background" (macOS keeps a disabled record until the app is removed). The menu bar part raised no privacy prompt.
`docs/shots/menu-bar-light.png`, `docs/shots/menu-bar-dark.png`.

When the app is replaced while the switch is on, macOS can refuse to start the menu bar part until it is registered
again; Settings shows "Not running now." with "Start again" (SPEC section 8, known limits).

## After an update

Seen 2026-12-07 on a development Mac: macOS started the menu bar part once and kept that process for ten hours while
the app was rebuilt many times, so the new icon and panel never showed. A released app had the same fault after
every update, until the next logout. Since then (`Sources/OortCleanMenu/OwnBuild.swift`,
`MenuAgentControl.atLaunch`, `SettingsModel.menuAgentAtLaunch`):

- At the app's launch, with "Show in the menu bar" or the reminder on, and once per launch:
  - turned off in Login Items, or no menu bar part in this copy: nothing is tried; Settings' line says so;
  - running from another copy of the app, or started before its executable file was last created or changed (the
    file's status change time, which a copy cannot carry over): registered afresh (off, then on), which starts this
    build;
  - running and looking like this build: told with the usual notice. The menu bar part compares the file at its own
    executable's path with the one it started from (device, inode, size, modification time, read at its start) and
    quits when they differ. 3 s later, if it is not running, it is registered afresh;
  - registered but not running (macOS refused it, for example after the app's signature changed from ad hoc to a
    certificate), or not registered: registered afresh.
  A refusal is shown on Settings' line ("macOS did not add it: ..."), never tried again in the same launch.
- The menu bar part does not watch its own file. Quitting the moment the app is replaced would leave no icon until
  the app is opened or the person logs in again, because macOS does not start a login item again after it quits;
  the old build keeps running until then, and its own check runs at the app's next notice. Decided by the builder
  2026-12-07, revertible.
- The Dev build: `scripts/dev-app.sh` needs no step of its own. In Real mode the launch step above runs; in dummy
  mode, whose switches are in memory, the same step runs once on the Dev build's own preferences
  (`Sources/OortCleanDev/DevMenuAgent.swift`), so a rebuild reaches the Dev build's menu bar part too.
- Seen 2026-12-09 in a clean guest with the updater (`docs/RELEASE.md`, "Updates"): 0.1.0 in Applications with
  "Show in the menu bar" on, updated by Sparkle to 0.1.1. After "Install and Relaunch" the old menu bar part was
  gone, a new one was running from the replaced bundle's executable (a new file), and the app ran as 0.1.1. No
  logout and no prompt were needed.

## Budgets

`scripts/budgets.tsv`: at most 1,000,000 bytes on disk, one executable, an accessory app, and with the panel closed at
most 15 MB, 0.05 % of one core and 0.5 wakeups a second over 60 s. Measured with the agent's own flag, which shows the
item whatever the switches say, waits 10 s, then reports its `proc_pid_rusage` over the given seconds and quits:

```sh
scripts/budgets.sh --agent --app "build/DD/Build/Products/Release/oort clean.app"
```

It runs the binary straight from the bundle, twice at once (free space in the bar, and icon only). It is not
registered as a login item, opens no window and raises no prompt. Figures: `docs/PERFORMANCE.md`, "Budgets".

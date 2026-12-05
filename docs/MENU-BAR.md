# The menu bar part

Built 2026-12-05 (the owner chose "a small login item"). Off by default. When the person turns on "Show in the menu
bar" in Settings, a small separate app, `oort clean Menu.app`, shows an icon in the menu bar with a plain menu of
readings. The app itself is unchanged: it still quits with its window.

## What it is

- A login item in the app's `Contents/Library/LoginItems`, registered with `SMAppService.loginItem(identifier:)` only
  from Settings' switch (`Sources/OortCleanUI/Model/MenuAgentControl.swift`, the one file allowed to name the API in
  `scripts/budgets.tsv`). Turning the switch off tells it to quit and unregisters it. Nothing of this runs at the
  app's launch, and nothing is asked before the switch is turned on (SPEC section 3, rule 9).
- macOS lists it under oort clean in System Settings, General, Login Items. If the person turns it off there,
  Settings says so and offers "Open Login Items".
- An accessory app (`LSUIElement`): no Dock icon, no window, one status item, an `NSMenu`, not a popover. AppKit,
  Foundation and its own module `OortCleanMenu` only: no SwiftUI, no scan engine, no rules (`scripts/budgets.sh`
  checks the binary; `Tests/OortCleanMenuTests` checks the sources).
- Its bundle id is the app's with `.menu` (`com.oortdrive.clean.menu`; the Dev build's is
  `com.oortdrive.clean.dev.menu`). It reads the app's names from the app bundle it sits in, so the Dev build's part
  reads the Dev build's preferences and opens the Dev build.

## What it shows

| Line | Read with | When |
|---|---|---|
| Free space, of the total | `statfs` on the home folder's volume: the figure the Overview shows | menu open: every second; closed, with the figure in the bar: once a minute |
| Memory in use, of the total, and memory pressure | `host_statistics64(HOST_VM_INFO64)`: app memory, wired and compressed, as Activity Monitor adds it up; pressure from `kern.memorystatus_vm_pressure_level` once, then by the dispatch memory pressure event | menu open: every second |
| CPU in use, and "running hot" or "slowed by heat" when macOS says so | `host_statistics(HOST_CPU_LOAD_INFO)` between two readings; `ProcessInfo.thermalState` (no degrees: they need private calls) | menu open: every second, from the second reading |
| Battery: percent, and charging, on power or on battery | `IOPSCopyPowerSourcesInfo`; the line is hidden on a Mac with no battery | menu open: every second |
| Network: bytes in and out per second | `getifaddrs` counters of every interface but loopback; it opens no connection | menu open: every second, from the second reading |

Then, from the app's last look (`menu-summary.json`, below): "Junk: 3.2 GB can go…", which opens the app at Junk,
and "Open oort clean". At the foot, "Settings…" opens the app's Settings and "Quit" quits until the next login.

The readings are rows of plain text, not items to press. Every action uses the app's link (`AppLink`:
`oortclean://junk`, `oortclean://overview`, `oortclean://files`, `oortclean://settings`), which only brings the
window forward at a place. The menu bar part never cleans: only a person, in the app's own window, runs a clean
(SPEC section 5).

The bar shows an icon only. "Show the free space beside the icon", a second switch, adds the free space as text
("118 GB": whole GB from 10 GB, one decimal below). It is read once a minute and the text is set only when it
changes: setting a status item's title costs about 50 times what the readings cost, even when the text is the same.

## The low-disk reminder

"Remind me when the disk is nearly full" (off by default) runs the same menu bar part, with its icon only if "Show in
the menu bar" is on too. The menu bar part is registered while either switch is on and unregistered when both are
off.

- It compares the free space (the same `statfs` figure) with the threshold, 10 GB unless the person picks 5, 20 or
  50 GB in Settings. It checks at every reading it makes anyway (once a minute with the figure in the bar, every
  second with the menu open) and at least once an hour.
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

- Menu closed, icon only: no timer at all. The process sleeps until the menu opens, a switch changes or memory
  pressure changes.
- Menu closed, free space in the bar: one `statfs` a minute (10 s timer tolerance), nothing else.
- Menu closed, icon only or no icon, with the reminder on: one `statfs` an hour (5 min tolerance).
- Menu open: every reading once a second, on a timer in the common run loop modes so it goes on while the menu tracks.
  CPU and network start again from the moment the menu opens, so a figure is never an average over the time it was
  closed.

## What the app saves for it

While "Show in the menu bar" is on, the app saves `menu-summary.json` in its own folder under Application Support:
when it saved, what Junk's ticks would free at its last finished read, and the bytes of the person's own files when
the app shows the offer of oort. It is written when those figures change after a finished Junk read with no clean
running, and once when the switch is turned on, readable by this user only. It is deleted when the switch is turned
off and by "Forget what was scanned". The menu bar part reads it when the menu opens, from the opened file itself:
not through a link, a regular file of this user, at most 4 KB (`MenuFile`).

Any process of this user can write that file, and nothing can keep a same-user process out. So the menu bar part
bounds what a written file can show, with its own reading of the disk (decided 2026-12-05 after a hostile review):
the summary is not shown when its time is in the future or more than 7 days old (suggested), or when a figure is
below zero or above the space in use. What stays possible: a forged figure that passes those checks, for example a
Junk total the app never read, shown until the app writes the file again. Junk's figure only opens the app, which
reads Junk itself.

## The offer of oort

At most one quiet line at the foot of the menu, "Your own files take 412 GB. Keep them in oort…", and only when the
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

## Budgets

`scripts/budgets.tsv`: at most 1,000,000 bytes on disk, one executable, an accessory app, and with the menu closed at
most 15 MB, 0.05 % of one core and 0.5 wakeups a second over 60 s. Measured with the agent's own flag, which shows the
item whatever the switches say, waits 10 s, then reports its `proc_pid_rusage` over the given seconds and quits:

```sh
scripts/budgets.sh --agent --app "build/DD/Build/Products/Release/oort clean.app"
```

It runs the binary straight from the bundle, twice at once (free space in the bar, and icon only). It is not
registered as a login item, opens no window and raises no prompt. Figures: `docs/PERFORMANCE.md`, "Budgets".

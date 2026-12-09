# The Dev build

"oort clean Dev" is a second app built from the same sources. It adds a dev window and a dummy mode, so the
interface can be explored, pressed and filmed without touching a real disk. The released app contains none of it.

## Run it

```sh
scripts/dev-app.sh                     # build, check, launch in dummy mode (the default)
scripts/dev-app.sh --scenario developer
scripts/dev-app.sh --real              # this Mac's real files
scripts/dev-app.sh --build-only        # build and check only
```

The script signs the Dev build with the first Apple Development certificate in the keychain, so that a Full Disk
Access grant survives a rebuild. With an ad hoc signature macOS ties the grant to one exact build and refuses the
next one, while System Settings still shows the switch on. `OORTCLEAN_DEV_SIGN=<identity>` names another certificate,
and `OORTCLEAN_DEV_SIGN=-` keeps the ad hoc signature. With no certificate the build stays ad hoc and the script says so.

The script runs `xcodegen` and `xcodebuild` through the shared lock, with DerivedData at `build/DD`, and builds
`build/DD/Build/Products/Release/oort clean Dev.app`. Before it launches, it runs the built app with
`--dev-self-check`, which prints the mode, the bundle id, the support folder and the engine and session the launch
would use, and stops the launch unless dummy mode answers with the dummy ones. It quits a running Dev app first,
never the released one. Quit the Dev app with Command-Q, or `pkill -f "oort clean Dev.app/Contents/MacOS/"`.

The app starts in the mode its launch flag says: `--dummy` is dummy, `--real` is real; the dev script always passes
one. A launch with no flag (System Settings' "Quit & Reopen" after granting Full Disk Access, the Dock, Finder) comes
back in the mode last chosen in the dev window (`OortCleanDevMode` in the Dev app's defaults), dummy when none was
ever chosen. Every launch writes how it was started (the parent process, the launch event and the flags) and every
quit why it quit (the menu, or which process sent the quit event) to the log, category `launch`:
`log show --last 1h --predicate 'subsystem BEGINSWITH "com.oortdrive.clean" AND category == "launch"'`. A Dev app
that "Quit & Reopen" did not bring back (seen once on 2026-12-05) was not explained from the code: the next one is
read from these lines.

## Separate from a real install

| | Released app | Dev build |
|---|---|---|
| Name | oort clean | oort clean Dev, a DEV badge on its Dock icon, "Dummy data" or "Real files" beside the traffic lights |
| Bundle id and preferences | `com.oortdrive.clean` | `com.oortdrive.clean.dev` |
| Icon | `icons/app/AppIcon.icns` | the same file; the DEV badge is the Dock tile's label, drawn at run time |
| Application Support (index, holding folder, journal of cleans) | `oort clean` | `oort clean Dev` (Info.plist key `OortCleanSupportFolder`) |
| Xcode target | `OortClean` | `OortCleanDevApp`, flag `OORTCLEAN_DEV`, links `OortCleanDev` |

The released target neither links the `OortCleanDev` module nor sets the flag, and `App/` names the Dev code only
inside `#if OORTCLEAN_DEV`. A test reads `project.yml` and `App/` to prove both. `scripts/check-release.sh` builds the
released app and checks its binary for the Dev module's symbols.

## What dummy mode does

The whole interface runs on `DummyDisk`, a made-up Mac in memory (`Sources/OortCleanDev/Dummy/`). Every figure comes
from that one state, so after a clean the Map, the free space, Junk and Recently removed all change together; a
put-back reverses it; freeing gives the space back. The timings are the measured ones (`docs/PERFORMANCE.md`):

| Step | Realistic |
|---|---|
| Saved Map at launch | about 15 ms, then a fresh Overview about 50 ms later |
| First-ever scan | first sizes after 45 ms, ten updates a second, biggest first, done after about 3 s |
| Junk's scan | 1.5 s |
| A clean | 0.35 s plus 30 ms an item, at most 2.2 s; an owner command counts as 8 items |
| Freeing | 0.45 s plus 30 ms a GB, at most 2.4 s |
| Put-back | 0.3 s plus 25 ms an item, at most 1.6 s |
| Files read | about 0.8 s, streaming the largest files |
| Apps read | 1.2 s |
| A change on the disk | a fresh Overview 0.4 s later |

The clean, put-back, free and Apps timings are not measured; they are set to feel believable.

## What dummy mode does not do

- One real step: at launch, when the Dev build's own preferences have a menu bar switch on (turned on in Real
  mode), the Dev build's menu bar part is made this build, as the app does (`docs/MENU-BAR.md`, "After an update").
  It reads those preferences and never writes them.
- It reads, moves and deletes no file, runs no command, writes no journal of cleans (SPEC section 10) and opens nothing on the network. Opening the oort website,
  oort itself or System Settings, showing an app in the Finder, or opening the app again, only says, in the sidebar,
  what it would do. macOS's questions for Desktop, Documents and Downloads are answered by the scenario.
- The dummy code (`Sources/OortCleanDev/Dummy/`) never names the core's scanner, rule matcher, removal engine,
  Overview session, apps reader, file manager, process runner or preferences. A test reads those files and fails if
  one appears.
- The made-up home folder is `/dev/null/sample`. `/dev/null` is a file, so nothing can exist under it: a dummy path
  that reached a real file call by mistake would fail.
- Tests run a whole flow (scan, clean, free, Files remove and put back, an app removed) while listening to every folder the core's
  scanners open, and expect none.
- It loads no rules file: the dummy report carries its own titles. The app still reads its own font from its bundle.

## Scenarios

| Scenario | What it shows |
|---|---|
| A 256 GB Mac, nearly full (default) | about 9 GB free, 12 GB of junk, a clean held 2 days ago, Downloads and Movies read for Largest, Old and Duplicates with two groups of duplicates, five apps (Video Editor open) and two removed apps' leftovers. Junk is over 5 percent of the used space, so the Overview shows no line offering oort (SPEC section 7) |
| A 2 TB Mac with little junk | 940 GB free, under 1 GB of junk, large films and virtual machines |
| A full Mac of photos and films, little junk | about 6 GB free of 256 GB, about 0.6 GB of junk, own files the largest part: the Overview shows the line offering oort (SPEC section 7) |
| A developer's Mac | 70 GB of build leftovers, owner commands, a clean past its 7 days that is freed at launch |
| First launch, no saved scan | no saved Map: the first-ever scan streams in; nothing held, no folder read |
| Nothing left that can go | Junk is empty; the Map has no orange |
| Part of the disk cannot be seen | no Full Disk Access: a larger hatched block, Trash needs access, Documents cannot be opened for Largest, Old and Duplicates |
| A clean with skipped and failed items | two caches are skipped because their app is open, one build folder fails to move |
| First launch: the access choice, everything allowed | the card over the app first; "Allow full access" is granted 4 s after System Settings would open, and the hatched part shrinks; folder by folder, each of macOS's three questions takes 1.4 s and is allowed |
| First launch: folder by folder, Documents refused | the same, with Documents refused: it stays in the hatched part and is never asked again |
| First launch: every request refused | full access never appears (after 12 s the waiting card offers "Open again", which only says what it would do), and every folder is refused; the app works on the rest |

## The dev window

It opens beside the main window at launch, and from the Dev menu (Command-Shift-D). Every control applies at once.
It opens at 460 by 640, can be resized down to 400 by 320, remembers its frame (under `dev-2`; frames saved under
`dev` by earlier builds are not read) and always stays 12 pt inside the screen's visible frame, also when the screens
change. Its content scrolls inside it and never sizes it. Renders: `oortclean-shots <folder> --dev-panel-only`.
Four groups, top to bottom:

- Mode: Dummy or Real, with which is active and what it means. Switching to Real asks first, every time.
- What to show (Dummy only; in Real a line says so): the scenario, a pop-up menu grouped under Macs, First launch,
  System Data and Edge cases, with one line about the chosen one. Choosing one starts the made-up Mac again.
- Jump to: the review, the keep-or-free question, the result, Recently removed or the oort offer; reset the dummy
  disk.
- How it feels: delays realistic, instant or three times slower (Dummy only); animation speed 1x, 0.5x, 0.25x or
  0.1x, which slows every spring of the Map and every fade and glide (`Motion.slowdown`); Reduce Motion on or off
  for this app only; the look (system, light or dark); the frame counter, which shows the last Map transition's frame
  interval and main-thread time in the sidebar; re-run the last Map animation (the tree before the last change, then
  the tree now); reset the detail level of every page.
- Touch and input: the last input (below), the touch experiment switch, and replay the last press as a tap (a press
  of zero length, as a touchscreen delivers it: the same press and the same action, dummy mode only).
- Last input, read-only: the event as the system delivered it (kind, subtype, ms between down and up, and where), the
  touch if one was seen (contact to lift in ms, touch experiment only), the press drawn (in, held and out in ms,
  frames, and whether no press was seen before the action), what followed (the Map's frames and ms, or the motion a
  tab change or a review asked for), and "Action ran": "not yet" while a tap's action waits for its press-in, then
  yes with the frames of press-in drawn before it ("yes (the control, after 11 frames of press-in)"), or no until a
  control's action runs after the last click or touch. A tap that shows its press with "Action ran: no" is the failure PR 31 caused. If a press looks
  wrong on a touchscreen, read these five lines out. Clicks are recorded by an event monitor, which never takes an
  event from a control.
- Touch gestures (experiment, unconfirmed): off by default, and the released app never has them. Off, a finger
  reaches every control and the Map only through the click AppKit emulates, as before PR 31, and nothing of ours sits
  in its path. On adds, on macOS 27: SwiftUI touch gestures on each control (a press from contact, a peek after a
  0.5 s rest, larger areas for small controls), a touch observer on the Map and one on the window for "Last input".
  The lift of a touch inside a control then runs its action too, and a tap that arrives by both paths runs it once
  (`PressDedup`). Not confirmed on a touchscreen: whether these gestures stop the emulated click, and whether the
  larger areas take clicks around small controls. Turning it on or off starts the dummy disk again.

## Add dummy data for a new tab

1. Give the tab's model its data through `Services`, as the other tabs do. Anything that reads the disk or acts on
   it is a closure or a protocol there, never a direct call to the core from the model.
2. Add what the tab shows to `DummyDisk`: leaves with a new `DummyLeaf.Role` if the tab removes things, so a removal
   goes through the same dummy engine as every other removal (freed at once, or held when the Settings switch keeps
   removed things), and the Map and the free space follow.
3. Fill the closure in `DummyDisk.services()` with an answer from the disk and a delay from the clock.
4. Add the tab's data to the scenarios in `DummyScenarios.swift`, and a jump in `DevJump` if it has a state worth
   reaching at once.
5. Add the new core types to the forbidden list in `Tests/OortCleanDevTests` if they read or change the disk.

The Apps tab shows the made-up apps of `/Applications`, each with its support files and caches named by its
identifier, and the leftovers of removed apps. Removing an app or a leftover frees its folders like any other
removal (held as a clean of the Apps tab when the Settings switch keeps removed things). A made-up app has no bundle on disk, so the system would draw its generic document icon: in dummy
mode each shows a sample icon instead, a glyph on a continuous plate in a palette tint (`SampleAppIcons.swift`). With
real files each app shows its own icon.

# oort clean: how it looks and moves

Written 2026-12-04. The rules every screen follows. The values live in `Sources/OortCleanUI/Design/Tokens.swift`;
this file says why and when. A later screen that breaks a rule here changes this file in the same pull request.

## 1. Visuals per tab

The app is visual where a picture says more than a list, and only there. Each tab gets the picture that fits it.

| Tab | Visual | State |
|---|---|---|
| Overview | The Map: a squarified treemap of the disk's used space | Built |
| Junk | The pile (section 8): one block per rule that found something, sized by what it frees, packed like a small Map; pressing a block opens that rule's review in place | Built |
| Overview, Largest, Old and Duplicates | The same Map, with the person's own files lit in the files colour and everything else as quiet "Other files" blocks, their list beside it, and "Keep in oort" (SPEC section 7: the oort offer appears only next to a person's own files) | Built |
| Apps | Tiles that fill the stage, each sized by the app's true size (the app plus its data), largest first, in a quiet tint so the icons carry the colour; pointing at a tile outlines it and the detail line under the tiles gives its name, its size and when it was last opened, when that is known; pressing a tile opens the app's page on the stage: its icon and name as the title, what removing it frees as the figure, its parts as one calm bar over one row each | Built, on the stage 2026-12-07 |
| Apps, what removed apps left | A state of the Apps pane on the stage, opened by "Review leftovers": one calm bar of everything removed apps left, split by app, the ticked share filling in with the colour of what can go, one row high; then one row per removed app, largest first, with the set's `app-missing` mark on the apps tint where its icon would be, a name made from its identifier with the identifier under it, a thin bar of its share, its size and one tick for the whole app. A row opens in place to its parts | Built 2026-12-07 |
| Apps, what runs in the background | A state of the Apps pane, opened by the quiet "Runs in the background": blocks of even width that fill the row, in three sections (left by removed apps, in the colour of what can go; belongs to an app, in the apps tint with the app's icon in the block; tied to no app); an item oort clean leaves alone is in the grey of what no app may touch, with a lock. Each block is titled with a readable name (a label such as `com.sample.nightly-backup` reads "Nightly backup"). The count is said once per section; no sentence under the figure, and the detail line is empty at rest. Pointing at a block gives the detail line (how it runs, the app, who signed it); pressing it opens its page on the same stage: the app's icon and name as the title (without an app, the item's block and its readable name, the raw label as the quiet line under it), then three tiles of even width, each a mark from the set with its state in a few words: Runs (how, and whose), Program (on this Mac, or gone as the dashed `app-missing` mark in the colour of what can go) and Signed (the signer, a macOS tool, or not known). What keeps it from oort clean's action is a mark and a few words under the tiles (the lock and why it is left alone, left by a removed app, a label another item uses). The tiles are as tall as the tallest one's words (2026-12-07; they had a fixed 168 pt with empty space inside). The paths, the label and the command are one quiet line under the tiles, with the rest of the page: the plist's place at rest, the pointed tile's raw string on hover, selectable, with Show in Finder and Copy in its context menu. Back and the one action in the button row; no sentence explains the button | Built 2026-12-05; page and names 2026-12-07 |
| Overview, Tune up | A state of the Overview's pane, opened by the quiet "Tune up" chip in Details, in the row under the Map that the block under the pointer, the access line and the offer also use, at rest and when neither line applies; else first in Details (2026-12-07): a grid of equal tiles in three bands set apart by space (runs as you, asks for an administrator's password, opens macOS's own place), no headers and no dividers. A tile is the task's mark from the set, its title and its one sentence, and the whole tile is the button. The top corner draws its state: a lock on a task that asks for the password, an arrow on one that opens macOS's place, a ring while it runs, the done coin or the attention coin after; how it ended takes the sentence's place (the whole reason on hover). The sentence keeps two lines whatever it says, so a tile never changes size; while one task runs the others dim, and the tile that runs or has run keeps its mark and title at full strength (2026-12-07). Hover outlines the tile, as an Apps tile | Built 2026-12-05, tiles 2026-12-07 |

Every tab draws its picture on the same stage (section 8).

### Hover: the detail line, never a card

Decided 2026-12-05 after the owner's report ("this hover is choppy and it covers elements"; and in Apps, "broken
hover effect": the card was cut by the grid's scroll and repeated the tile's own words). Nothing floats over a picture.
Every picture (the Map, Junk's pile, the Apps grid, System Data, a view's Map) does the same two things, one component
(`Design/DetailLine.swift`):

- The block pointed at is outlined inside its own edge: 1.5 pt in the block's text colour at 55 %, 2 pt in from the
  edge with concentric continuous corners, never over its label. The 2 pt band of the block's own colour keeps the
  outline apart from what is around the block (on the dark Files Map a folder's tint is nearly the outline's colour). Nothing grows: the lift on hover of the pile's blocks (1.5 %) and the app tiles (3 %)
  is gone, so no block is clipped by the scroll view or the picture's edge, first row, first column and last row
  included. A press still gives inward (section 4). On the Map the outline is on exactly the block a press would act
  on (`MapHit.target`).
- The detail line, one row of 28 pt directly under the picture and above the buttons, says what it is: the block's
  colour as a chip (on the Apps grid, and for an app's item in the background, the app's own icon in its place:
  see the Apps part, section 8), its whole name (cut in the middle only when the row is too narrow, so the last part of a path
  stays), its kind in secondary text, one short sentence when there is something useful to say ("Build leftovers are
  in Junk."), and its size at the right in tabular digits. When the row is narrow the sentence goes first, then the
  kind. With nothing pointed at it is empty and keeps its height (2026-12-07: the hints "Point at a block to see what
  it is" and "Press a block to go inside it" are gone; the blocks' own hover and press say they can be pointed at).
  On the Overview it is the row of the access line and the offer of oort: those show when nothing is pointed at and
  come back after. On the Overview's Map the second part of the row is the folder's real path, in place of its
  category, which the block's colour already shows.
- The row is always there while the picture is the whole middle, so nothing moves when a block is pointed at or left
  (`WindowSizeTests.pointingAtABlockMovesNothing`). Where a list shares the middle (a rule's items, the review list,
  Files with Details open, a clean's steps) the line is not shown and the picture keeps the room.
- Moving between blocks cross-fades the outline and the row in 100 ms on the ease-out curve; the size does not roll.
  Crossing a gap keeps the last block for 120 ms, so the row does not flash empty between blocks. With Reduce Motion both
  swap at once.
- The same line serves the keyboard's focus on a block and a finger resting on one (the Dev touch experiment).
  VoiceOver reads the same words for the same block (`DetailInfo.accessibilityLabel` and `accessibilityHelp`).
- Tooltips stay only for text cut short (section 9); a block's description is the line's, not a tooltip's.
- Why the card was choppy: it was placed where the pointer entered the block and made anew for every block
  (`.id(hover.id)` with an opacity transition in `MapSection.swift` and `FilesView.swift`), so it jumped in steps and
  faded in and out in two places at once, over the blocks being read. The pointer's work was also more than it needed:
  every move asked `MapHit.target`, which filtered every block and built a dictionary of all of them. Now pointer moves
  are gathered to one per display frame, the block under the point comes from a grid index kept while the Map rests
  (`MapHitIndex`), the page hears only when the block changes, and the outline is two reused layers whose opacity
  fades (no layer is made while the pointer moves, implicit actions off).
- Measured 2026-12-05 on the M5 Pro MacBook with `oortclean-shots --hover-bench` (also printed by `--bench`): a
  pointer path of 240 frames at 120 Hz across a Map of 1,981 drawn blocks (a synthetic tree of 2,000, packed with the
  bench's dense measures), 11 block changes, the same harness on both versions, three runs each. Main-thread time per
  frame: before, median 0.179 to 0.183 ms, 99th percentile 0.72 to 0.79 ms, worst after the first draw 0.99 to 1.03 ms;
  after, median 0.0004 ms, 99th percentile 0.43 to 0.47 ms, worst after the first draw 0.62 to 0.75 ms (four runs, the last on the head rebased onto PR 40). The first
  SwiftUI draw of a run costs 7 to 9 ms in both (fonts and caches warming, off screen). Not measured on a real 120 Hz
  screen, and the before figures count one move per frame: a trackpad that sent more moves per frame cost the old code
  that much more each frame.

### The Map

- Bigger block, more space. Free space is not drawn; the header says how much is free.
- One colour per category (section 2, Colour). What can go is orange wherever it sits. What a clean moved and holds
  for undo is a lighter step of that orange. No gradient, no shading, no 3D.
- The used space the scan could not add up (the owner, 2026-12-07; SPEC section 2, "The Map"; it replaces the hatched
  block named "Not visible to this scan" or "Not explained"). With Full Disk Access it is a child of "macOS and
  system" named "Only macOS can read": the system colour at its depth's step like any other child, no hatch, and the
  group's figure grows by it. Its hover line names no kind (its name says it) and says, short enough to fit at 960
  points, what it holds and that no password is asked ("Admin-only folders and disk bookkeeping. No password
  asked."; with a local snapshot, "Local snapshots, admin-only folders and disk bookkeeping."). System Data, pressed,
  says it whole. Pressing it opens System Data. Without Full Disk Access, while places that need it were refused, it is
  its own top block, hatched in the unseen grey, named "Needs Full Disk Access" with its size; its hover line is
  "Folders macOS keeps closed until Full Disk Access is on."; pressing it opens the access choice. The hatch is drawn
  only on that block. At 800 points the detail line drops these sentences as it drops any that does not fit.
- A block too small for its label keeps its name and size: the pointer on it lights it and the detail line names it
  (`MapHit`: a block with no labelled block around it is its own target), and the legend names every colour of a
  top block on the Map ("Held" and "Needs access" only while their block is there).
- Children inside a block are a lighter or darker step of their parent's colour, alternating with depth. A block
  keeps its colour when the Map zooms, because the step comes from its depth from the whole disk, not from the zoom.
- At least two levels show at once. A block draws its children only when its label fits above them, so no block is
  left without a name. A folder that is nearly all one folder is drawn as one block named for both.
- Labels only where they fit whole: the name and the size with tabular digits. Below 42 pt of height only the size
  shows; below 24 pt, nothing. A label is never clipped. A name too long is cut in the middle while 10 characters or
  more stay, else the block shows its size alone: a name never ends in a stump (2026-12-07, `MapLabels.fitted`).
  Before it is cut, a name too long for one line takes two, broken between words, when the block is 14 pt taller than
  a one-line label needs (56 pt) and each line fits whole (2026-12-08, `MapLabels.nameLines`). A block that draws its
  children inside keeps one line: its children start under a one-line label. A block with the can-go mark keeps its
  label's first line clear of it; a size alone that does not fit beside the mark is not shown. A pile tile follows the
  same order: two lines where the tile has room, then the cut.
- Names (2026-12-07, `MapPlaceNames` in `Map/MapAdapter.swift`): a place macOS or apps keep has a plain name from one
  table ("App data" for `~/Library/Application Support`, "App sandboxes", "Shared app data", "Xcode and simulators",
  "macOS working files" for `/private`, "App data, all users" for `/Library`, "macOS itself" for the system volume
  and the container's other volumes); a folder of the person's own, and any place not in the table, keeps its real
  name ("Pictures", not "~/Pictures"). The real path is the detail line's second part on hover and the menu's Copy
  Path.
- What I pressed is what responds (the owner, 2026-12-05, replaces "go inside the block one level under the current
  one"). A press acts on the deepest block under the point that is drawn with its own label, the block the person
  can read and aim at; a block too small for a label belongs to its nearest labelled ancestor, and a press within 6
  points of a labelled block's edge (`MapHit.slop`) still means that block. The Map zooms so that block becomes the
  root, and the press is drawn on it, with everything inside it. A block with nothing inside is offered to the page
  (a view of Details picks the file, the Overview opens System Data for the remainder); otherwise the Map goes into
  the folder that holds it. The trail above the Map shows the way down; its first step goes home, "Back" goes up one level, as do the
  Escape key, a swipe right and the mouse's back button. Arrow keys move between top blocks, Return goes in.
- Pointing at a block outlines it and the detail line under the Map says its name, kind, where to deal with it and
  size (Hover, above), for the same block a press would act on (`MapHit.target`).
- What can go stays visible at any scale (decided 2026-12-04, without lying about size). An orange block is drawn to
  scale when it is big enough to draw. When it is too small or too deep for the Map to draw (1.24 GB on a 2 TB disk,
  for example), the smallest drawn block that holds it carries the orange mark: an 8 pt square with continuous
  corners, 6 pt in from the block's top right corner. The mark is not to scale and never claims to be; the block's
  label keeps its true size, and the header and the Clean button give the true figure of what can go. Zooming in
  turns the mark into the orange block it stands for. `MapLayoutEngine` sets it (`PlacedBlock.mark`), and
  `InstantMapTests` checks that what can go is always either drawn or marked.
- At launch the Map saved by the last scan is drawn at once, in the first frame, with no motion, and the line under
  the figure says its age after the free space: "9.4 GB free of 245.11 GB. Scanned 2 hours ago." (2026-12-07; before,
  "From the scan of 14:02. Updating.", when every launch read the disk). Nothing is read until the person presses Scan
  (SPEC section 2, Overview); then the clause gains "Updating." until the reads are done. When the fresh scan arrives,
  blocks ease to their new sizes in place;
  sibling order holds, so nothing re-sorts. A first-ever scan shows the top folders as they are found, biggest first.
  Before any scan the Map's place is the quiet box with the drive mark and "Press Scan to see where your space went.",
  the size the Map takes, so nothing moves when it arrives.
  Since 2026-12-07 changes on disk while the app runs are not followed: the Map changes at a Scan, and a clean marks
  what it removed. Nothing is ever cleaned from the saved Map: Junk plans only from
  its own fresh read.
- Every block one or two levels under the focus is a VoiceOver element with its name and size; pressing it goes in.
- Every block has a context menu (2026-12-07): a right click, a Control-click or a two-finger click on a block, at
  any depth, in the Overview's Everything and in its views, or VoiceOver's and Full Keyboard Access's "show menu" on a
  block element or on the Map for the block the arrow keys chose. It acts on the same block a press would (`MapHit.target`). Items, in
  order: Remove; Quick Look, Show in Finder, Copy Path; Never Touch This, the list's names. It is the system's
  own menu. While it is open the block keeps the pointer's outline and the detail line, so the person sees which
  block it is for. A block that must not go keeps "Remove", disabled; a block that is no single place has every item
  disabled, so a right click never does nothing. No text is added to the page. "Remove" opens the exact list in place on
  the Overview (SPEC, Your own files); a folder in that list is drawn as one orange block, and after the removal the Map
  closes over it in place.
- The legend, the bands, the remainder, the Full Disk Access offer and the sentence about Storage settings are in
  the Overview's Details (section 7), below the Map.

## 2. Colour

The Map is colourful (the owner, 2026-12-04). The fills come from the oort website. Tokens: `Design/Categories.swift`.

| Token | Light | Dark | Text on it | Used for |
|---|---|---|---|---|
| categoryFiles | #1B2F86 | #345CD6 | white | the person's own files |
| categoryApps | #2A8371 | #2A8371 | white | apps |
| categoryDeveloper | #F2C94C | #F2C94C | #1D1D1F | developer and agent data |
| categorySystem | #8EA6F0 | #8EA6F0 | #1D1D1F | macOS and system |
| canGo | #FF5C1A | #FF5C1A | #1D1D1F | what a clean would remove |
| unseen | #8A8D94 with a hatch | same | #1D1D1F | used space that needs Full Disk Access to read |

- These fill Map blocks, bar parts and legend swatches only. Never a text colour, a box ground or a button. The one
  filled button of a screen stays `Palette.press`.
- A category keeps its colour everywhere. Legends list them in the table's order.
- Children are a step lighter or darker than their parent (16 % toward white or black). The step goes lighter when
  the label still reaches 4.5:1 there, darker otherwise.
- The label colour on every fill and step is white or #1D1D1F, whichever has more contrast, and it is at least 4.5:1.
  `CategoryTests` computes it for every fill and step in light and dark.
- In Apps every tile is a quiet tint of categoryApps (86 % toward white in light, 72 % toward the window's ground in
  dark), with ink or white labels by contrast, so the app icons carry the colour (2026-12-04, replaces the full
  categoryApps fill). A tile's area is that of a square whose side grows with the square root of the true size,
  between 64 and 168 pt; the tiles then fill the stage at those ratios (section 8); the icon is the app's own.
- In Junk the pile's ticked blocks are canGo exactly. A rule that found something and is not ticked is a quiet step
  of canGo (72 % toward the ground). The held block of a clean is the held step. In the freeing moment the held
  block shrinks into its place on the disk picture, and the part the disk gained becomes a block of canGo exactly
  (round 2, 2026-12-05: the space given back is the one orange of the result, so it reads at a glance).
- Each kind of file has a tint of categoryFiles (`Category.FileTint`): movies the files colour itself, disk
  images and installers 35 % toward black, pictures 45 %, archives 62 %, documents 78 % and other files 90 % toward
white. Folders alternate 16 % and 30 % toward white with depth (30 % and 55 % in dark, where the files colour is
  lighter), so no file has its folder's colour. Files set aside are one block per folder, 90 % toward white (72 % toward
  the ground in dark).
- The sidebar puts each tab's glyph on a squircle in the colour of what the tab is about: the Overview categorySystem
  (the whole disk), Junk canGo, Apps categoryApps. Settings, about no part of the disk, takes
  the bars' neutral `Palette.graphite` with a white glyph (2026-12-05; no new colour).
- Every tint above keeps its label at 4.5:1 or more; `StageTests.everyStageTintKeepsItsLabelAt4_5To1` computes it.
- The veil between the app and the card of the first open (`Palette.veil`; the owner chose the card on 2026-12-09)
  is the text colour #1D1D1F at 22 % in light and black at 50 % in dark, made as the quiet button's shadow is. It is
  the app's only dimming and not a new hue.
- No other colour is added without the owner.

## 3. Corners

- Corners are continuous (Apple's continuous corner curve) everywhere, except pills and circles. Decided by the
  owner on 2026-12-04.
- SwiftUI: `RoundedRectangle(cornerRadius:style: .continuous)`. Core Animation: `cornerCurve = .continuous` on
  every layer with a corner radius. Core Graphics: `blockPath` or `addBlock` in `MapRenderer.swift`, which use the
  system's own continuous shape.
- A picture of a piece of macOS keeps macOS's own shapes (the owner's exception, AGENTS.md). The first open's
  picture of the Full Disk Access list (`FullAccessListPicture` in `AccessView.swift`) is the one in the app;
  its box is still continuous, and its switches are pills and circles.
- Nested corners are concentric: an inner radius is the outer radius minus the inset. The Map's radii are 10, 6 and
  2 pt with a 4 pt inset.
- A corner never exceeds half the shorter side, also while a block animates between sizes.
- `MapTests.cornersAreContinuous` fails on a circular rounded rectangle, a Core Graphics rounded rect (use
  `blockPath`), a layer corner radius in a file that sets no continuous curve, a table without its own row view, or
  the system's header bar.
- A selected row in a list is drawn by oort clean, never the system's square band (the owner, 2026-12-05: "we should
  keep the nice corners"). The list of a view of Details: an inset highlight, 4 pt from the list's sides, with
  continuous 8 pt corners; adjacent selected rows read as one group, their outer corners rounded and the edges between
  them joined. With focus it is the press colour with white text (5.76:1 light, 4.66:1 dark); without focus a quiet
  step of the press colour toward the box with the text colour, both lines (`SelectionTests`). The header draws only
  its titles and the sort mark. Keyboard, shift and command selection and VoiceOver stay the table's own. The other
  lists in the app have no selection: they tick.
- Cost: on the Map's layers the corner curve is drawn by the GPU; the main thread's work per frame does not depend
  on it. The still drawer uses the system's continuous shape for every block; it serves the renders only, so its
  cost is outside the frame budget. No block falls back to a circular corner.

### Icons

- oort clean draws its own interface with the oort icon set, the same marks as oort, and never with system symbols
  (2026-12-06). One library: `OortIcon` and `Icon` (`Sources/OortCleanUI/Design/Icons.swift`), from the generator in
  `icons/` (its README has the set's rules and how to add a mark). Marks shared with oort keep its names and drawings;
  the ones oort clean needed are drawn to the same rules.
- A mark is template only: it takes the foreground style like the text beside it; a part behind is the set's second
  tone. Palette tokens only. `size` is the text size it stands with: the mark is drawn 1.4 times that (an 18 pt
  mark beside 13 pt text, as in oort), and in the layout it takes its ink's width and `size` in height, as a symbol
  did, so the ink matches the symbols it replaced and nothing around it moves.
- The set has no sharp corner and one line weight, so a mark sits with the continuous corners of section 3.
- Kept as they are: each app's own icon, pictures of macOS, and the controls macOS draws (a menu's checkmark, a
  disclosure macOS draws). Chevrons, ticks and checks oort clean draws itself are the set's.
- The sample icons of dummy Macs and renders stand in for other apps' icons, so they stay system symbols on a plate.
- The menu bar glyph is the oort mark with its near disc as a pie, a quarter out: the disk in use.
- The app's icon (2026-12-07, `icons/app`): the oort family mark of three discs on the rising diagonal in brand blue
  on a near-white tile, with the family's fine film grain, in the macOS icon shape with the system's shadow. The near
  disc is the pie of the menu bar glyph, but whole: its lower right quarter stays in place in the lightest tone,
  set off by the same gap as the discs. Every tip and inner corner is rounded at one radius, the notch's inner corner
  concentric with the slice's so the gap stays even, and a soft blue shadow lifts the mark off the tile. oort's own
  icon is the inverse, white discs on a blue tile, so the two read as a pair; the mark sits where oort's does. The
  16, 32 and 64 px images are drawn for their pixel grid (no grain, no lift, a larger mark, the slice's gap in whole
  pixels; none at 16 px). The menu bar part carries a small copy, because macOS shows the posting app's icon on the
  reminder's notifications. Only the default tile exists (`docs/SPEC.md`, known limits).
- `IconLibraryTests` fails when a system symbol comes back into the interface or a mark has no vector.

## 4. Motion

- What may animate: position, size, corner radius and opacity. Never colour, never blur, never shadow.
- The Map moves on critically damped springs (`MapAnimator.omega`, 38 rad/s): no overshoot, 95 % of the way in
  125 ms, within half a point of rest by 300 ms. Everything else uses one ease-out curve, cubic-bezier(.16, 1, .3,
  1), with the durations in `Motion`: hover 150 ms, fade 200 ms, glide 240 ms, roll 280 ms, press 100 ms.
- Every step is under 300 ms. Nothing waits for an animation: a press during one takes effect at once.
- Interruptible: a new target never moves a block by itself. A block keeps its position and its speed and turns
  toward the new target. A second press mid-zoom continues from where each block is.
- Identity: a block has the same id in every layout (a hash of its path), so a zoom, a clean or a new scan moves the
  blocks that are there instead of drawing new ones. Siblings keep their order unless one grows past twice the one
  before it.
- Zoom: the pressed block grows to fill the Map and fades, its children move to their new places, new blocks grow out
  of it, and the blocks around it are pushed off the Map as by a camera. Going back reverses it.
- Data changes (a scan, a live change): blocks that go shrink to their centre and fade; blocks that come grow out of
  their centre; the rest reflow.
- A clean folds every orange block into the held block: each heads for the held block's middle and fades as it
  arrives, while the rest reflow. A put-back unfolds them from the held block back to their places: the same path the
  other way.
- A first-ever scan's blocks arrive biggest first: each top block starts 18 ms after the one before, at most 140 ms
  after the first; children follow their top block. While that walk runs, the used space it has not read yet is one
  block, "Not read yet", drawn as an outline (no fill, a 1 pt edge in the calm outlines' quiet edge colour, its name and
  size in the quiet text colour), always last in the order, so the Map's whole is the used space from the first frame:
  a block only grows and the outline gives way (2026-12-08, "A scan" below).
- Labels: a new figure cross-fades in 200 ms on the GPU, never switches at once. A label shows only on a block whose
  size is within 10 % of its size at rest (gone past 30 %), so the labels of a parent and the children growing out of
  it never meet mid-zoom.
- Draw order is set by each layer's `zPosition` (level, then blocks that leave under blocks that stay), so a new
  layout adds and removes only the layers that changed.
- The stage's blocks (Junk's pile, the held block, the meter's moves) use the Map's spring in closed form
  (`SceneMotion`), so the app and the offscreen films draw the same motion: arrivals grow out of their centre biggest
  first, 18 ms apart and at most 140 ms after the first; leavings head for where they go and shrink to a fifth while
  they fade; a block's label shows only within 10 % of its resting size. A new target keeps each block's position
  and speed. The timeline runs only while something moves.
- A press on a tab's row takes that tab to its top layer (the owner, 2026-12-05: "when i press on the tab it should
  take me back to the top layer"; `AppModel.select`). Pressed again, the tab shown goes back to it: the Overview's
  Map zooms out to the whole disk on its springs, Details and System Data close; Junk returns from a rule, the review
  list or a clean's review to the pile; a view of the Overview's Details from a review, its removal or the offer to its
  Map; Apps from an app's
  page, its review or the leftovers to the grid. Another tab opens at its top layer. Ticks stay as they are, a
  clean's result stays until it is answered, and while a clean or a freeing runs nothing changes. Whenever the Map is
  zoomed in, its trail and "Back" show, also during a clean's steps.
- A tab change moves the new stage 12 pt up into place while it fades in over 240 ms on the ease-out curve; the old
  stage fades out in half that time. The sidebar's selection is one block that slides between rows on the spring.
- Hover outlines a block and lifts nothing (section 1, "Hover", 2026-12-05; before, a pile block lifted by 1.5 % and an
  app tile by 3 %); a press gives by 3 % (100 ms) and comes back
  on the same curve, at least `PressTiming.minimumVisible` (120 ms) after contact. The Map's pressed top block gives
  the same way, with every block inside it, around its middle. A press is drawn from a timeline (`PressCurve`), so a
  press of zero length still draws whole.
- Apps: a removal shows the app's tile above the exact list; when the items move, the tile folds to its centre and
  fades on a spring with no bounce (280 ms), and the result is a state of the pane. Tiles that come or go when the
  list is read again grow from or shrink to their centre. With Reduce Motion they fade.
- The card of the first open (section 7) comes and goes with its veil's fade and 3 % of scale, the press's own
  step (a fade alone with Reduce Motion). It changes between its choice and its waiting state as states of the one
  card, with the reveal (a glide, or a fade with Reduce Motion). Its waiting dot breathes
  in opacity only, 0.9 s each way; it is still with Reduce Motion. The calm outlines (`StageCalm`) breathe the same
  way while Apps is read, each block 0.18 s after the one before (2026-12-07); still with Reduce Motion. A scan on the
  Overview and Junk draws no breathing outlines since 2026-12-08: its picture is the result building itself ("A scan"
  below). Other calm states draw no outlines. These are the only repeating motions in the app.
- Reduce Motion: nothing moves or resizes; a tab change and the stage's blocks only fade. The old picture fades out
  over the new one in 200 ms. Figures change in
  place with a fade, and still end on the exact number.

### A scan

Decided 2026-12-08 (the owner: "i still dont like the scan animation its just that static looking"). Other cleaners
play a loop while they scan; here the picture is the data, so a scan is the result building itself in front of the
person. Nothing new animates: blocks move on the stage's spring, figures roll, text cross-fades. No percentage, no time
promise, nothing added on top of the page. A progress indicator, first left out, was added the same day (the owner,
2026-12-08: "also the scan should have a progress bar or a progress visualiser like cleanmymac"), below.

- Junk reads its rules one by one (`Matcher.report(onEvent:)`, `Services.junkReading`). Each rule's group, with what
  its items free, is final when it is matched, so its block arrives at its final size and never changes again while
  the read runs. The findings reach the page through `ThrottledFeed` at most six times a second
  (`JunkModel.feedInterval`, 1/6 s); a finding that comes just after a delivery waits at most that long. Nothing is
  delivered once the read ends, and the end is the same `apply` as a whole read's, so the page's last state while it
  ran is its result.
- The pile: a block arrives growing out of its centre in its real colour (ticked, or the quiet step), and the blocks
  already there give way on the spring, biggest first within one delivery, 18 ms apart. Over an earlier result (a
  launch with a saved read, or Scan again) every block of that result turns into an outline the moment Scan is
  pressed: its fill fades out in 200 ms and a 1 pt quiet edge stays, with its name and no figure. When its rule is
  read, its fresh block takes the outline's place: the fill fades back in and the block moves and resizes from the
  outline's place on the spring. A rule that finds nothing now takes its outline away (shrinks to its centre and
  fades). An outline too small to be a block is left out, never a chip. Before the first block or outline the box
  shows the search mark and "Looking for what rebuilds by itself." with no outlines; it keeps the detail line's room,
  so the pile arriving moves nothing. While the read runs no block or chip can be pressed and Review waits, disabled.
- Scan again is on every result (the owner, 2026-12-08: "also make it so users can rescan whenever they wish"): one
  quiet button in the button row of the Overview, Junk and Apps, beside "Details" or "Review", on the simple page and
  with Details or Review open, and on an empty or failed read. On Apps it says "Look again", the word its app page
  and a running app's line already use. While any read or a clean runs it waits in its place, disabled, as Review
  does, so the row never moves. Command-R and View > Scan Again do the same press. Before the first scan the filled
  Scan is the page's only way to read. `RescanControlTests` holds this.
- The headline is what can go of what was read so far, with "can go so far" beside it, rolling up with the figure's
  roll; "Looking…" until something that can go is found. It never falls during a read: each rule adds its own bytes
  and nothing else changes them. The sidebar's Junk figure and the Clean button's say the same figure. When the read
  ends "so far" goes; the figure and the blocks are already where the result draws them, and the buttons enable.
- The line under the headline names the rule read now: "Reading app caches…", the rule's short name, its first word in
  lower case when it is a plain word. It changes at most twice a second (`JunkModel.lineInterval`), so it can be read.
  On the Overview it takes the place of the free-space line while the rules are read.
- The progress indicator (`Design/ScanBar.swift`, 2026-12-08): one slim track, 240 by 4 pt, 8 pt under the header's
  last line, in the header's own gap above the picture, so it takes no room and nothing moves when it comes or goes.
  The same place and size on Junk, the Overview and Apps. Its fill is the press colour, its track the box's tone; both
  are pills. The fill is how far the scan is, a count of what is done out of what there is, never a time and never a
  number on screen: Junk, the rules read out of the rules to read (`JunkScanEvent.starts` gives the count, each matched
  rule is one); Apps, the apps whose size is final out of the apps listed; the Overview, the bytes its walk of the
  disk has read out of the volume's used bytes (the quantity "Not read yet" shows shrinking), with Junk's rules and
  Apps' read, when they read beside it, as equal shares (`ScanMeter`). A read that ends first keeps its whole share
  until the scan is over. A Scan over a saved Map brings it up to date with no sizes on the way, so the walk's share
  is empty until it is done, in a moment. Scan again and Look again use the same measures, from nothing. The fill
  moves on the Map's spring, retargeted at each hand-over of the feed the scan already has (no timer of its own); it
  never moves back, and a total that grows holds it where it is. At the end it fills and fades in 200 ms, in the step
  "so far" goes; a failed read fades where it is. The timeline runs only while it moves. Reduce Motion: the fill steps
  and the indicator fades. VoiceOver: one element, "Scan", its value in tens of percent, not announced as it changes.
- The Overview: its headline is Junk's figure, so it counts with it. The Map's orange follows the read rule by rule:
  what the earlier read marked stays orange until its rule is read again. A first-ever walk of the disk (or one with no
  saved Map) draws the Map from its first sizes, six times a second (`OverviewSession.pageInterval`), with "Not read
  yet" as the outline described under "Motion" above, last in the order. At its end the walk's tree gains its depth
  and the used space no scan could add up: children grow into their blocks, "Not read yet" leaves, and the remainder
  ("Only macOS can read") grows in. This is the one hand-over that moves, because the depth is known only at the end.
  A Scan over a saved Map brings it up to date in a moment and eases blocks to their new sizes, as before.
- Cost: findings reach the main thread at most six times a second; each delivery lays the pile out once (a few dozen
  blocks) and the Map once, off the main thread, as a new scan's result always did. Nothing runs after the read.
  Measured with `oortclean-shots --scan-bench` (docs/PERFORMANCE.md, "The scan's motion").
- Reduce Motion: nothing moves or resizes. Each delivery's blocks fade in at their size so far, outlines fade, and the
  figure changes in place with a fade.
- A read with nothing found ends on "Nothing left that rebuilds by itself."; a failed read shows the failed state and
  no figure or orange of what it had found; without Full Disk Access the rules that cannot look say so in Review, as
  before; while macOS asks about a folder (the first-launch choice folder by folder) the rules read on beside the
  question, as before, and the line goes on naming them.
- Films: `oortclean-shots <folder> --scan-film-only` draws every frame of a scan at 30 frames a second, 2x, dark, at
  the window's default size, for Junk and the Overview, from a first scan and over an earlier result
  (`film-scan-junk-first-dark`, `-junk-again-`, `-overview-first-`, `-overview-again-`), on a dummy Mac with a fixed
  timeline (`ScanFilmShots.swift`), through the same model code the app runs (`ScanFilm`). The films draw the progress
  indicator from the same closed form the app plays (`ScanBarTrack`).

### A step of a page

Decided 2026-12-08 after the owner's report that Junk's pile becoming a clean's result, and back, was not smooth. The
films of that change showed the old and the new words of the header on top of each other, the figure's digits
blurring into a blank line, two filled buttons crossfading ("Clean" and "Done" read as one smudged word), the blocks
set aside fading over the disk for 200 ms, and the disk's caption doubled. A step of a page (Junk's pile to a clean's
steps and its result, and back; the review opening and closing) now follows one rule: the old leaves
first and quickly, the new comes in after it, and nothing is read twice.

- What gives way to something else in the same place swaps (`Design/Swap.swift`): the old fades out over half a fade
  (100 ms) on an ease-out; then the new fades in over a fade (200 ms) on the curve. The whole step is 300 ms, and the
  new shows only once the old is gone (`SwapTiming`). The opacities are drawn from the clock, as the stage's blocks
  are: a view that comes in the same update its fade starts loses SwiftUI's delay, and the first build of this read
  the new words over the old. Opacity only, so it is the same with Reduce Motion.
- It covers the stage's title, its figure, its sentence and its note; the disk's "Free now" and "Of" captions; the
  quiet controls of the lower left; and the filled button's name.
- The room the words take is the new words' from the moment of the change and moves on the glide, while the old
  words keep their own lines until they are gone (`SwapStack`). A sentence of two lines that becomes one closes up
  once, on the glide; it never holds both, so the picture never moves down and then jumps up.
- The figure, the sentence and the note are always in the header, as words or as nothing, each with the gap above it
  inside. A part that goes and comes back within a step (a result's sentence, then a scan's) swaps instead of being
  cut. A second change while a swap runs carries it on: the old words go on leaving, or the words coming in leave
  from where they are.
- A figure rolls only from a number to a number ("5.8 GB" to "6.1 GB"); a figure that becomes words or a blank line
  swaps (`SwapKey.figure`). The words beside it swap on their own (`SwapKey.qualifier`; "so far" comes and goes
  without a swap), so a figure that stays while its words change stays: Review's "12.45 GB can go" becoming
  "12.45 GB chosen of 18.45 GB found" changes only the words. The first build swapped the whole line there, and the
  page's top went blank for two frames.
- One filled button through every step: Scan, Clean, then Done. It never leaves and comes back; its name rolls when
  only its number changes ("Clean 12.45 GB" to "Clean 13 GB") and swaps when the name changes ("Clean" to "Done").
- The pictures hand over as a tab change's pages do: the disk comes in at once on the glide, so the ticked blocks
  that fly into it have it to land in, and the pile leaves in half a fade (`AnyTransition.picture`). Going back,
  the pile comes in and the disk leaves the same way. Junk's pile and its lists (Review, a rule's items, every item)
  hand over the same way: with the swap's order a picture that large left the stage blank for two frames.
- Blocks that are not ticked fade where they are in 120 ms on an ease-out (`SceneMotion.setAside`), gone before the
  disk is read; ticked blocks leave on the stage's spring, as before. With Reduce Motion every block fades in 200 ms.
- Live films: `oortclean-shots <folder> --live-films-only [--only <film>]` plays the real app in a real window on the
  screen of the Mac that runs it, on a dummy Mac, and records every frame the window server shows, at 2x and dark,
  at the window's default size, with the app's motion slowed (`--slow`, 4 by default) so no frame is missed: a clean
  that frees nothing and Done (`clean-zero`), a clean that frees space and Done (`clean-real`), the sidebar's tabs
  (`sidebar`), the review opening and closing (`review`) and the Overview's Details (`details`). Each run then plays
  the same presses at full speed and writes, per press, the longest main-thread busy span, the frames that came late
  and the longest gap between two frames (`stalls.txt`). `--reduce-motion` plays them with Reduce Motion, and
  `--stall-only` plays only the timed run, for a profiler. Reading the view back instead of the window server
  (`--read-back`) misses SwiftUI's fades. Run it only where nobody works at the screen: it opens a window.

### Touch

On macOS 27 a finger on the screen reaches the app in two ways. AppKit emulates the mouse for any view that takes
mouse events: a tap arrives as a mouse down and a mouse up a fraction of a millisecond apart, both at the lift, with
the pointer moved there and back around it (so a hover turns on and off at once); a touch that moves at once scrolls;
a rest of 0.325 s then a move drags; a rest of 0.725 s is a right click; a pinch is a magnify. Gesture recognizers,
and SwiftUI gestures given `inputKinds: .directTouch`, see the touch itself from contact. Event monitors and
`sendEvent` never see the touch. The sources, and what is not confirmed, are in the pull request that added this part.

- A touch is a press like any other: the same press, the same motion after it. Nothing that follows a press (a
  zoom, a tab change, a pile or clean scene, a review opening) depends on hover or on the input.
- A finger reaches a control or the Map only through the click AppKit emulates for it, exactly as before PR 31:
  the Button's own action runs, and the Map's `mouseUp` zooms. Nothing of ours (a touch gesture, a recognizer, a
  larger hit area) sits in a touch's path. PR 31 put SwiftUI touch gestures on every control; on a touchscreen a tap
  then showed its press but its action no longer ran, most likely because those gestures took the touch so the
  emulated click never reached the button (not confirmed on hardware). They are now a Dev-only experiment, off by
  default (docs/DEV.md, "Touch gestures").
- The press is drawn from the clock, since a tap arrives as a mouse down and up at once; it shows for at least 120
  ms (`PressTiming.minimumVisible`), longer than the press-in, so it is always drawn whole.
- The press-in shows before the action (PR 35). Before, a tap's action ran in the same turn as its press began, and
  the action changed the page at once (a tab change, a review, the Map's zoom, a tile replaced by its page), so the
  press was drawn on a view already gone or behind a page being built: on the owner's touchscreen no press showed.
  Now a press shorter than 90 ms (`PressTiming.actionDelay`: a tap, a quick click, the keyboard, VoiceOver) runs its
  action when its press-in has shown, on the first frame after 90 ms from contact; the release then plays into what
  follows. A press held 90 ms or longer runs its action at the lift, with no added wait. The action runs once; a newer
  press of the same control runs a waiting one first; a control that goes away never runs it. The Map does the same
  with its own display link. Nothing wraps an action in a transaction without animation, and the Dev build's
  animation speed and Reduce Motion are off unless chosen, so what follows a tap moves as after a click.
- Hover has no touch equivalent by default: a finger cannot fill the detail line. With the Dev
  experiment on, a finger that rests 0.5 s on a block (`PressTiming.peek`) shows what hover shows and its lift does
  not press; a small control is pressed by a finger over 44 by 44 points (`Size.touchTarget`); the lift of a touch
  runs the action too, once per tap whichever of the two paths arrives first (`PressDedup`).
- Scrolling with a finger is the system's. A pinch on the Map does nothing; a two-finger move scrolls the page.
- Reduce Motion: a control's press is drawn as before; the Map's press is not drawn, since nothing on it resizes.
- Not confirmed on a touchscreen (built and tested without one): that a tap runs every action again with the
  experiment off (the path before PR 31, which the owner saw work), and anything the experiment does. The Dev
  window's "Last input" says for each tap whether an action ran.
- Films of a zero-length press: `docs/shots/film-press-button-light.png`, `-pile-block-`, `-sidebar-row-` and
  `-map-block-`, drawn by `oortclean-shots <folder> --press-films-only`. The same command draws a tap followed by
  what it starts: `film-tap-then-zoom-map-block-`, `film-tap-then-tab-change-`, `film-tap-then-rule-pile-block-` and
  `film-tap-then-page-apps-tile-` (light ones in `docs/shots/`). The app page arrives with SwiftUI's reveal, which an
  offscreen renderer cannot stop midway, so that film shows the page at rest after the action.

### The frame budget and how to measure it

- Budget: no main-thread work over 4 ms per frame while the Map animates with 2,000 blocks; 120 Hz pacing.
- How the Map meets it: one Core Animation layer per block, composited by the GPU. Each frame sets only what
  changed, with implicit animations off. Layouts and label images are made off the main thread. The display link
  runs only while something moves.
- Offscreen: `swift run -c release oortclean-shots --bench [sizes]` runs every transition at 120 Hz with synthetic
  trees and prints, per transition: blocks drawn, layout time off the main thread, the one-time apply, and the
  main-thread time per frame (median, 99th percentile, worst). The layers are not on a screen there, so the render
  server's share is not counted.
- Where nobody can press (a server Mac), `defaults write com.oortdrive.clean OortCleanZoomBench -int 6` zooms into the
  largest top blocks and back by itself once the Map is fresh.
- Launch: every run logs, in category `launch`, how many ms after the process started each step came, ending with
  "first map frame".
- On a real screen: `defaults write com.oortdrive.clean OortCleanFrameLog -bool YES`, then each transition writes one
  line to the log (category `frames`): frames, frame interval median, 99th percentile and worst, main-thread time
  per frame, and frames that took more than 1.5 intervals. Read with
  `log show --last 5m --predicate 'subsystem == "com.oortdrive.clean" AND category == "frames"'`.
- To film a transition, `defaults write com.oortdrive.clean OortCleanSlowMotion -float 10` plays the Map's motion ten
  times slower. Frame times are read at normal speed.

## 5. A clean, and the freeing moment

Freeing the space is the reward, not a notice. Rule (the owner, 2026-12-04): **the result of an action is a state of
the pane, never an element on top.** No card, popup, sheet or dimming for a clean's review or result. (The one card
in the app is the first open's, section 7: it asks a question before anything is read, it is not a result.) The structure is
CleanMyMac's (the content area itself becomes the result, the sidebar stays, a quiet action at the lower left and
"Done" at the lower right); the look is oort's: no gradient, no 3D art, no exclamation mark.

- One pane changes state in place, on the stage (section 8): the step's title where the tab's name was, the step's
  figure, its sentence, the tab's picture, quiet controls at the lower left, the filled button at the lower right.
  In the Overview the Map stays the same view through every state, 200 pt above the exact list and 260 pt above a
  result, so its own motion carries the moment. Junk's picture is the pile, and the clean is a scene of it (below).
- A clean frees the space (the owner, 2026-12-05; SPEC rule 8). The flow: the page (the pile, the Map) -> one press
  on the filled button -> the freeing scene -> the freed state with the true gain. No "moved" step, no question, no
  "Held for 7 days" block, no "Put back" in the normal flow. One filled button per page, and it frees. Junk's and the
  Overview's Clean go straight to work; Junk's "Review" is the quiet way to see the list first.
- Review, only for a person's own files, copies and an app with its parts: "Remove 38 GB", the figure, one sentence
  that ends "This cannot be undone.", plainly, in the text colour, no warning colour; the list; Cancel at the lower
  left (Escape), the filled button at the lower right. A pane, not a sheet.
- With "Keep removed things for 7 days" on in Settings: the clean folds into the held block (section 4) and ends in
  "Moved to Recently removed", the moved figure rolled up, one line ("214 items are held for 7 days and can be put
  back. The space is freed after 7 days, or when you say."), "See what was moved", "Put back" and "Free now" quiet
  at the lower left, "Done" at the lower right. No question.
- Freeing: the held block empties in place (it fades out over about 120 ms while it keeps its room, so the room
  reads as free space), then the rest of the Map closes over the room on the usual springs.
- Junk's scene, freeing at once (2026-12-05, round 3): the pile -> the ticked blocks leave into the disk picture,
  each heading for the place where the block given back opens, while what is not ticked fades in place (in 120 ms
  since 2026-12-08, section 4, "A step of a page") -> the block
  given back opens -> the figure. Nothing rests over the disk's blocks while the engine works (round 4, 2026-12-05;
  replaces the "Freeing" block that stood there).
- Junk's scene with the switch on (2026-12-04, round 2 on 2026-12-05): moving and moved, in the pile's own frame:
  the ticked blocks slide together into one held block ("Held for 7 days" with the moved figure) in the pile's place,
  packed at its true size with the rules that were not ticked, which stay where the pile has room for them at 38 %
  opacity. No card, no bar. Freeing: the disk picture takes the frame and the held block shrinks, on the stage's
  spring (within half a point by 300 ms, interruptible), into the held part of the disk's used space, so the stage is
  never empty while the engine works. Freed: the held block turns into the block given back while the figures roll.
- The disk picture (`Views/DiskPicture.swift`, round 4, 2026-12-05, replaces round 2's slice and lens; the owner on
  the lens: "this looks very confusing i like the overall idea but execute it better"). The volume as one row of
  blocks in true proportion, with the Map's 3 pt gap and its continuous 10 pt corners (at most a third of the shorter
  side), filling the stage's frame like the Map and the pile. Left to right a person reads: what is on the disk, what
  was just given back, what was already free. The used part is the Overview's category colours (your files, apps,
  developer, system, and the hatched part that needs Full Disk Access when the Map has it), from the Map's own reading, in true proportion of the used space the volume
  reports. With "Keep removed things for 7 days" on, what is held is its own block in the held step, labelled "Held",
  between the used part and what is given back. The block given back is canGo at its true width, never under 4 pt so
  it always shows. The free space is open ground: the box colour with a quiet 1 pt edge, labelled "Free" while the
  engine works and "Already free" in the result. Nothing is drawn over the blocks.
- A block wide and tall enough carries its name and figure at its lower left (name over a 26 pt Funnel Display
  figure, then name over a 13 pt figure, then the name alone), as the Map labels do; labels drop out by width before
  anything is cut, and fade over the last 4 pt of a resize instead of switching. A band's figure is the Map's own
  reading. The block given back carries "Freed" and "+N" when they fit. Since 2026-12-07 the parts of the disk that
  stay (the bands) carry one label size, name over a 13 pt figure, whatever their width, so only what was given back
  is loud; a band too narrow for that label, but tall, carries its name and figure turned to read upward along its
  left edge, so every coloured block of the result is named. A band under 20 pt wide stays unnamed.
- When "+N" does not fit inside the block given back, it stands in a callout: a pill of canGo with the ink label
  (a pill, the allowed exception to continuous corners), 24 pt tall, in a lane of its own above the row, with a 2 pt
  stem down to the middle of the block. The pill stays inside the picture's left and right edges while the stem stays
  on the block. The lane is there only when a callout shows, and is decided by the end of the roll, so the row never
  jumps. "Free before" at the left and "Free now" (rolling, the stronger of the two) at the right under the row, with
  the engine's figures. Apps and the Overview show the same picture in its small form, 136 pt tall, under
  their own picture once space was freed: same rules, the callout still shows.
- Motion (section 4): the pile's ticked blocks arrive at the place of the block given back; the block given back
  opens from zero to its width while the used part to its left gives up the same width, so the row is always the whole
  disk; with the switch on, the held block shrinks by the same amount instead. "+N" rolls its digits with the headline,
  on the same progress. The callout fades in and settles 8 pt down over the last part of the roll. All of it is one
  progress, so a new state continues from where it is. Reduce Motion: the result is drawn at once and fades in with the
  stage.
- Nothing freed: no block given back and no callout; the headline and its sentence say it.
- Checked offscreen at 800 by 520, 960 by 640 and 1600 by 1000, light and dark, for a gain that is a large part of
  the disk (12.45 GB on a 245.11 GB dummy Mac), a middling one (16.51 GB on 994.66 GB), a tiny one (410 MB on 2 TB:
  the block at its floor, the callout carries the figure), nothing freed and a partial clean:
  `oortclean-shots <folder> --disk-cases-only` draws them all with a film each. In `docs/shots/`: `disk-*-960-light`,
  `disk-middle-960-dark`, `disk-middle-overview-800-light`, `film-disk-middle-light` and `film-disk-tiny-dark`.
- Freed: title "Space freed", the one big figure (Funnel Display, 40 pt, tabular digits) rolls up digit by digit to
  what the volume gained, read from the disk before and after, never rounded up. Under it, or as the whole picture
  in Junk, the disk picture: used space, the part just given back opening as an orange block while the figure rolls
  (its figure in a callout above the row when the block is too narrow for it), "Free before" and "Free now" with the
  true figures, "Free
  now" rolling. One calm line:
  that the figure was measured on the disk before and after, and how many items were deleted for good; it does not
  repeat the figure (2026-12-07). A difference from the list's figure is said in one
  more line. "See what was removed" at the lower left, one filled "Done" at the lower right, which returns to the
  fresh Map.
- It settles with one finishing touch, a check that settles in beside the title when the figure has rolled, and on
  a trackpad that supports it one haptic tap (`NSHapticFeedbackManager`, `.levelChange`). No sound by default.
- Put back from the pane or from Recently removed: the Map unfolds the held block, the reverse of the clean.
- An item whose delete began and could not finish (SPEC section 3 rule 8; 2026-12-07) is in Recently removed under
  its clean, in Junk, Files and Apps alike, on the one-line `ItemRow` (`NotDeletedRow`): the attention mark in the
  problem colour, its name, "Could not finish deleting. It cannot be put back." and its size. No "Put back". One "Free now" per
  clean (2026-12-07): the clean's own when it holds items, else on its first such row. A clean that holds nothing
  else shows only these rows, without its "Kept until" line. The result line after the clean or the free: "1 item
  could not finish deleting, so it cannot be put back. Free now in Recently removed tries again." One on the keep
  list whose delete may have begun says "On your keep list, so it is not freed. It cannot be put back." and has no
  "Free now". Recently removed's figure is what can be put back, as "Held now" in Settings; it is not shown when
  nothing can be.
- Compared on 2026-12-04, offscreen: the Map above the figure (chosen: it keeps the Map as the reward and fits the
  660 pt window without scrolling), the figure alone after the Map makes way (a jump when the Map leaves, an empty
  pane), and the result in place of the Map's header over the full Map (it does not fit the window). The other two
  are kept outside the repository for the owner.

## 6. Serious and fun

The app is a serious tool that is a pleasure to use, like a well-made instrument.

- The fun is in motion, timing, touch and small details: springs that settle, digits that roll, a press state on
  every pill button (it gives by 3 % for 100 ms; a row with a tick darkens its plate instead, section 9), hover that
  lightens a block, blocks that arrive biggest first during a first scan, orange that folds into the held block and
  comes back out of it.
- Never: mascots, confetti, sounds on by default, jokes in the copy, gradients, 3D art, countdowns, badges.
- Details are part of the work: edges on whole pixels at rest, no clipped label, no layout jump when a number changes
  width (tabular digits), radii and gaps from the tokens, dark mode checked, a focus ring where the keyboard is.
- An empty state is earned and plain: "Nothing left that rebuilds by itself."
- Ideas not built yet: an optional quiet sound for the freeing moment, off by default, with its own setting.

## 7. Simple first, control on request

Rule (the owner, 2026-12-04): a page opens simple, and control is one deliberate step away.

- A page opens with the picture, one headline figure, at most one short sentence, one filled button and one or two
  quiet controls. Nothing else.
- It has no more words than CleanMyMac's equivalent screens: 19 to 70 words, counted on its screenshots on
  2026-12-04. Counted here: every word and figure in the content area outside the picture; the sidebar and the
  Map's own labels are not counted.
- Detail is one step away, in the same pane: a quiet "Details" (or "Review") reveals it as a state change of the
  pane, never a sheet or a new window. The detail level a person opened is remembered between launches.
- Nothing is removed from the app by this rule. What is not on the simple page is still there, one step away.
- Before any removal the exact list is shown (SPEC rule 7), whatever level the page is at.
- The simple figure equals the detailed total. The Old view's headline ("in files you have not opened in a year") is the
  total of the "Old" list, and the list says its total (`FilesModelTests.theHeadlineEqualsTheOldListsTotal`).
- The reveal follows section 4: springs under 300 ms, a fade with Reduce Motion.

Overview, by default (the owner, 2026-12-07, swapped the weight; before, the figure was the free space and what can
go the sentence): the tab's name, what can go as the figure with "can go" beside it, as Junk says it, the free space and
the disk's size as the one quiet line under it ("9.4 GB free of 245.11 GB."), with the age of an earlier run's result
after it ("Scanned 2 hours ago."), the filled Clean button and a quiet "Details" and "Scan again", around the Map. The figure is the
Clean button's and the sidebar's (`CanGo`). With nothing found the figure is Junk's words, "Nothing left" with "that
rebuilds by itself" beside it; with something found and nothing ticked, "Nothing ticked"; never a large "Zero KB". A
second quiet line only for what a snapshot holds or what a clean holds. Before any scan (the first thing a new person
sees after the access choice): the free space as the figure ("9.4 GB" "free of 245.11 GB", the one true number then),
"Nothing is scanned until you ask.", which keeps the line the free space takes later, the quiet box with "Press Scan
to see where your space went." where the Map will be, and Scan as the filled button where Clean sits, so the main button never moves;
no Details, which has nothing to show yet. While the first scan runs, the figure is "Looking…" and the free space is
the line under it. Junk and Apps before a scan are the same family (2026-12-07): the headline "Not scanned yet" in words, set as
"Looking…" is, never the free space, which is about the disk; the same sentence; the box in the same place and size,
the detail line's room kept under it, with the page's mark and "Press Scan to find what can go." or "Press Scan to
list your apps."; their Scan reads all three tabs. On Apps the box moves up one line when the tiles arrive, since
Apps has no sentence after a read of this run; an earlier run's read keeps the line for its age. The sidebar shows Junk's figure from an earlier run's read too; the page says its age. When the person's own files are the largest part of the disk and little can be cleaned, one quiet line under the Map
offers oort (SPEC section 7; 17 more words, the figure and its unit counted as two, in `docs/shots/overview-offer-light.png`, moved out of Details on
2026-12-05 because it never showed there).
The trail shows only once the Map is inside a block. Details adds the trail, the "Tune up" chip in the row under the Map, the
legend with the sentence about the orange mark (on two rows when one does not fit), the disk's bar with the
remainder and the sentence about Storage settings, and the four bands with the Full Disk Access offer.

What is in System Data (built 2026-12-05; SPEC section 2, "System Data by cause"), 25 words by default in
`docs/shots/system-data-snapshots-light.png`, the same as Apps (`SystemDataStageTests`): a state of the
Overview's stage, not a tab. Pressing the Map's "Only macOS can read" opens it, and so does a quiet "What is in System
Data" in the Overview's Details. The title, the figure (what is neither the person's files nor apps) with "not your files
or apps", no sentence until a block is pressed (2026-12-07), the picture and a quiet "Back" (Escape). Every block
carries its name and its figure in one size, and its mark in one size, whatever the block's size.
The picture is the block language: one block per cause measured above zero, sized by its true size and packed by
Junk's pile layout, in categorySystem; the other named files in its step; the space the scan could not name in that
step too, named "Only macOS can read", or, without Full Disk Access while places that need it were refused, in the
unseen grey with the Map's hatch, named "Needs Full Disk Access" (the owner, 2026-12-07; it replaces "Not
explained"). A cause too small for its name and figure is a chip under the picture. Pressing a block keeps
it and quiets the others (38 %); the sentence becomes what it is, the note whether macOS gives the space back, and
its one safe action is the filled button (Software Update, Finder, Mail, Messages, Full Disk Access settings, or
Junk or Apps, which close the state and change the tab). A cause whose answer is "nothing to do" has no button and
says so. Blocks arrive on the Map's spring, biggest first, 18 ms apart and at most 140 ms after the first; with
Reduce Motion they fade. Renders: `system-data-snapshots-pressed-dark.png`, `system-data-update-pressed-light.png`,
`system-data-unexplained-pressed-dark.png`; the real app in a test guest: `guest-system-data.png`.

Junk, by default (`docs/shots/junk-light.png`): the tab's name, the figure that can go, one sentence
("Only what rebuilds by itself goes. The pale blocks stay.": the pile has no tick boxes, so the sentence names what is
seen; Review, which has them, says "ticked"), the filled Clean button, a quiet "Review" and "Scan again", around the pile. Only ticked
blocks (and the held block of a clean) take the large figure and mark; a block not ticked keeps one quiet size.
With something found and nothing ticked (after a clean's Done, or by the person's choice) the figure is the headline
"Nothing ticked" with no sentence, over the pale pile (2026-12-07), and the Clean button is not filled; with only a
tool's own cleanup ticked it counts what Clean runs, "1 tool cleanup" or "2 tool cleanups" (the owner, 2026-12-09;
before that day it was the words "Nothing on the pile", which contradicted the filled Clean, and from 2026-12-08 the
tool's folder size "for its own tool to clean", which the tool may not free at all), the same in Review, on the
Overview and on an empty read with a tool due, set as words that swap and never roll from a size, over
"Unavailable simulators runs its own cleanup. Its own tool decides what goes."; the Clean button and the sidebar then
carry no figure, since the tool decides what goes (2026-12-08). A tool whose cleanup ran is left unticked after Done
until it is due (SPEC section 2, Junk), so the page after such a clean is "Nothing ticked", not a tool to run again. A block an open app keeps pale adds the rule's own words: "Quit Chrome to clean Chrome cache." The Overview's line then reads "Nothing is
ticked to clean.", led by what a clean holds when it holds something ("2.5 GB is held for undo."), since that block of
the Map is often too small to carry its name. The ticked
blocks of the pile add up to the Clean button's figure (`StageSceneTests`); the tiles' figures, which the model still
computes, too (`JunkModelTests`). "Review" shows the
figure as "chosen of ... found", the tools that run their own cleanup, every item with its tick and its reason,
and Recently removed; "Scan again" stays in the button row beside "Hide". The Clean button shows the exact list at either level.
When a local snapshot holds part of what is ticked (SPEC section 4, 2026-12-05), the page keeps one figure, the "up
to" total, and its one sentence gains a second: "5.43 GB comes back at once, up to 7.02 GB more once macOS removes its
snapshots." (renders of every such state: `oortclean-shots <folder> --snapshots-only`). Each held row says
both figures on its line; the review adds once when macOS removes a snapshot; the done state's figure is the disk's
measured gain, and its sentence names the rest as later. A row of the review that a snapshot holds says it on its
line, beside its name (2026-12-07: rows are one line), and the done list says the same in the past tense, with the
same figure. A row a
snapshot another app made holds says so instead, with no "later" figure (SPEC section 4).

The views of the Overview's Details (2026-12-07, the owner chose to merge Files into the Overview; `oortclean-shots`
draws them as `overview-largest`, `overview-old` and `overview-duplicates`): Details has four segments, Everything,
Largest, Old and Duplicates. The simple page does not change. A view lights its files on the one Map in the files
colour, and everything else is the quiet "Other files" block. Its list shares the middle with the Map, as Junk's review
does, and keeps its header and two rows at the smallest window. The headline is the list's own total ("not opened in a
year" for Old, "in 9 files of 1 MB or more" for Largest), so the page states one figure and the list row carries none.
What "old" means is the Old segments' tooltip. The filled button is "Remove", disabled until something is selected;
it shows the exact list first. A folder that was not looked at is named in a quiet line with "See more". Recently
removed files of the person's own files are in Everything under the Map's legend, as Apps shows its own under its picture. In a window too narrow for
every quiet control, the offer steps aside until the window is wider (round 3, 2026-12-05).
Duplicates (a quiet word at the lower left of Files from 2026-12-04, a segment of Details since 2026-12-07) shows the
figure copies take; the Map with every copy lit, the ticked ones in the colour of
what goes, and the rest of each folder set aside as "Other files" (a copy's block ticks it, as its row does); one
group per file, headed by its kind's mark, its name and its size; one row per copy named by its folder with the
folder's mark, its own name only when it differs; the copy that stays has a lock in the tick's place and no figure.
No sentence while there are groups. "Back" at the lower left and "Remove" with the true gain at the lower right
(`docs/shots/overview-duplicates-ticked-light.png`, `overview-duplicates-review-dark.png`).
The offer of oort is a state of the pane too (the owner chose this design, option B, on 2026-12-07; it replaces the
title over three sentences and a footnote): the stage's title "Keep in oort", one figure with its words beside it
("not opened in a year"), the Map lighting exactly the files of that amount in their own tints with the rest of each
folder as quiet "Other files" and "Smaller files" blocks, then three marks of the oort set with short labels
(`encrypted` "Encrypted on this Mac", `cloud` "Still in Finder", `done` "oort clean stays free"; one line, stacked in
a narrow window), "Back" at the lower left and the one filled button "Learn about oort in your browser" ("Open oort"
when oort is on this Mac). No second headline, no paragraphs, no footnote. From the Overview's line the Map is the
disk's, with the own files lit and the rest as one quiet "Everything else" block per folder. `oortclean-shots
<folder> --window-pass --only offer` draws every entry at the four sizes.

Apps, by default (the owner, 2026-12-07: "i want every surface to be visual and nice"; replaces the sentence "Each
app is sized with what belongs to it." and the resting hint "Point at an app to see what it is", which explained the
interface): the tab's name, the figure of every app with what belongs to it, "in 18 apps", no sentence, the filled
"Review leftovers" when removed apps left something (a quiet one when it is under 1 MB, 2026-12-07), a quiet
"Details" and "Look again", over the tiles. The quiet "Runs in the background" is in the button row whenever the row
holds every label whole (the owner, 2026-12-08: "why is this on a different line"): at the row's trailing end, or
after "Look again" when the filled "Review leftovers" holds that end, as the Overview orders its own quiet buttons
after "Scan again". The width the row has decides it, not a fixed size (`ButtonRowFit`). Only when the row cannot hold
it whole (at 800 pt with Details open) does it sit at the end of the detail line under the tiles; no label is ever
cut. From 2026-12-07 it sat on that line at every width, which left the row's right half empty in a wide window.
"Look again" moved from that line, where only Details showed it, to the button row on 2026-12-08 (section 4, "A
scan"); at 800 pt with Details open no label of the row is cut (`RescanControlTests`, `AppsButtonRowTests`). The tiles add up to the figure. Details adds search, the order as one segmented control
(largest, name, least used; where an order's dates come from is said on hover of "Least used"), what was not looked
at as one row with its mark and "Open settings", and Recently removed; the tiles leave them room.
Recently removed says once per removal when it is deleted for good ("Kept until December 14, then deleted", with
"Free 10.1 GB now"), then one row per item with its folder and "Put back".

Pressing an app opens its page on the stage (2026-12-07, replaces a page off the stage with the title "Apps", the
figure demoted to a line, the facts as one chain "Version 1.0, signed by team SAMPLE, in /Applications" and a
paragraph above the list): the app's icon and name as the title, what removing the ticked parts frees as the figure
("frees", or "can go" when a local snapshot holds part of it), the app's facts as quiet marks of the set (version,
team or App Store, its folder, when it was last opened, and "Starts at login" in the text colour when it does), then
the app and what belongs to it as one calm bar (`BlockRow`): largest first, each block as wide as its share, the
ticked ones in the colour of what can go, the rest in the apps tint, the same seams as the bar, one row (36 pt) high at
every window size, each block with its mark, name and size on one line where they fit whole, else its mark and size,
else its mark (2026-12-07; replaces blocks as high as the room the list left, which in a tall window filled most of
the page in the colour of what can go). Then the parts, one row each, with the rest of the room, "Back" and
"Remove". The bar has nothing to press; the rows are the controls.

The Apps lists are pictures too (the owner, 2026-12-07: "this looks bad i want every surface to be visual and
nice"; replaces a card per removed app with its identifier as the title, the same two sentences on every entry and
every path always shown). One shared row for a part (`PartRow`), on the one-line row of every list (`ItemRow`, section
8; 2026-12-07, replaces a row of up to four lines): its tick, the set's mark for its kind (container, folder, caches,
settings, saved windows, web data, logs, scripts, starts at login), its name, then one quiet spot: a caution in the
text colour when there is one (who else uses it, why it is not ticked, why removing it frees nothing), else how it was
tied to the app in a few words where the path does not show it ("Its own record names the app", "Its program is
gone"), else its path while the pointer is on the row; the whole path on hover and "Copy Path" in the menu. A folder
that only shares the app's name is marked "May belong" in the text colour with the set's `unknown` mark; its tick
cannot be set, and hover on it says the whole caution ("Only its name matches. It may belong to this app; look before
you remove it."); "Show in Finder" stays at its end. No row on an app's page has a share bar: the row of blocks above
splits the app already, and a caution needs the room. What removed apps left (`LeftoversStage`, on the stage since
2026-12-07; `oortclean-shots <folder> --leftovers-only` draws it with one, eight and sixty removed apps): the total
as the figure with "left by N removed apps", one calm bar split by app (`BlockRow`), largest first, blocks too
thin to draw joined at its end, the ticked share filling in, one row high; under 1 MB the total is
said in the sentence and the bar thin, so a few kilobytes do not read as a headline. Then one
list: a removed app per row, largest first (`LeftoverRow`), its tick for every part at once (mixed when some are
ticked), its plate (the set's `app-missing` mark on the apps tile's tint: the app is gone and no copy of it is left to
take an icon from), a name made from the identifier's last parts (`LeftoverName`: `com.northwind.PhotoRestoration`
reads "Photo Restoration"; generic words such as "client" and random tags are dropped, unless two names would then
read the same), the identifier on a quiet second line, a thin bar of its share of everything removed apps left (every
row's bar starts at the same place and its length follows the window), its size in tabular digits and a chevron.
The rest of the row opens its parts in place, under it, with the reason oort clean calls the app removed said once
("Not on this Mac. It once saved its windows."); nothing above it moves and the buttons stay at the bottom. With one
removed app its parts show at once. Nothing is ticked for the person: the ticks are empty and "Remove" is off until
one is set; no sentence says it.

The first open (SPEC section 8; the owner chose it on 2026-12-09 from three rendered options, "A, card over the
app", with full access as the filled button; it replaces a screen of its own with two boxes of equal weight and no
filled button, 2026-12-04). A card over the app: 520 pt wide, in the window's middle, on the lifted ground with a
hairline edge, a continuous 16 pt corner and one soft shadow, over a veil (section 2) through which the Overview shows
with the free space as its figure. It is the one card in the app; a clean's steps and every detail stay states of
their pane (section 5). 70 words in `docs/shots/access-choice-light.png`, the card's own, its buttons counted: the title
"Let oort clean see your disk"; one sentence that says why and names Full Disk Access; three lines, each a mark of
the set beside its words (nothing about your files leaves this Mac, nothing is removed until you press a button,
turn it off any time in System Settings); one quiet line for folder by folder, how many questions macOS will ask and
for what; then "Ask me folder by folder", quiet, at the lower left and "Allow full access", filled, at the lower
right. The last words of a sentence that wraps are tied, so no line holds one word alone. When the card is opened
again later, a quiet "Not now" sits beside the filled button and closes it, and after a refusal the quiet button
offers to allow that folder in System Settings (`access-again-dark.png`). The waiting state (2026-12-07;
28 words in `access-waiting-dark.png`, 34 in `access-relaunch-light.png`): "Turn on oort clean", one sentence, and a
picture of the list in System Settings with oort clean's row, its real icon and its switch on, between two faint rows
that stand for other apps; no numbered steps. Under the picture one line, always there, "Waiting for full access"
with the dot, then "Back" and "Open System Settings" at the lower left. When macOS may need the app to open again,
the line becomes "macOS may need oort clean to open again." and "Open again", the one filled button, appears at the
lower right; nothing else moves. At 800 by 520 the card keeps 24 pt or more to every edge (`AccessCardOverTheApp`).
Under the Map, while part of the disk is not looked at: one line ("The hatched part needs Full
Disk Access.", or "Documents and the hatched part need Full Disk Access."; 2026-12-08, named for the cause like the
hatched block, it replaces "... not looked at.") and a quiet "See more" that returns to the choice, the same label as
the line under a view's Map; while macOS asks, the line names the folder it
asks about. In a test guest the same screens are in `docs/shots/guest-first-*.png`.

## 8. The stage

Decided 2026-12-04, from the owner's direction ("make visuals and animations and the app ui/ux much better, same idea
as cleanmymac but different design"). CleanMyMac's idea is taken: each tab opens on a stage with one picture, one
figure and one action in the same place every time, a scan you can watch and a result that is a scene. Its look is
not: no gradient, glass, 3D object or glow. The stage is `Design/Stage.swift`.

- Layout, the same on every tab and every step of a clean: the tab's name (or the step's title) in 15 pt secondary
  text at the top left, under it the one figure in Funnel Display 40 pt with tabular digits and a short qualifier
  beside it, then at most one sentence and one quiet note. The picture fills the middle. Quiet controls sit at the
  lower left, the one filled button at the lower right. There is no second answer beside it: a clean asks no question
  (section 5, 2026-12-05). The column fills the window, 48 pt from the sides, 24 pt from the top and bottom
  (round 2, 2026-12-05: the 880 pt cap is gone, so a wide window has no dead band; the picture scales and the
  buttons stay at the corners). Checked offscreen at the window's smallest size (680 by 460) and at 1600 by 1000.
  Round 3 (2026-12-05) changes the sizes below.
- The window's size belongs to the person (the owner, 2026-12-05: "keep the window size consistent no matter which
  input the person gives it"). Content never resizes the window: no tab, step of a clean, list or first-launch
  screen. The hosting view takes no size from SwiftUI (`WindowShell.host`, `sizingOptions` empty); with the default
  options a list's least size became the window's least size and the Junk review grew the window off the bottom of the
  screen. The window opens at 960 by 640, centred (smaller only on a smaller screen; the owner, 2026-12-05: "make the
  default window size a bit smaller", was 1040 by 700), its least content size is 800 by 520, it remembers the size
  and place the person set, and it is put back inside the screen's visible frame at launch and when the screens
  change (`WindowShell.swift`). The frame is saved under `main-2`: builds before PR 30 saved under `main` a frame
  their content had grown to most of the screen, most likely the frame that kept opening the window that large (not confirmed on the owner's Mac). A saved frame
  larger than the screen it opens on is not used; the window opens at the default instead.
- Every stage lays out inside whatever size the window has: the header and the anchored button row always show; the
  middle takes what is left. The picture fills it (PR 35, the owner, 2026-12-05): its bottom edge sits the same gap
  (24 pt) above the button row as its top sits under the headline, at every size. Only a list that shares the middle
  (the exact list, the list of what went, the offer, duplicates) gives the picture above it a band of its own; a meter
  keeps its own band and the Map takes the rest, and nothing holds height for what is not shown. `WindowSizeTests`
  checks the gap for every state at every size. A band with a height of its own (the Map above a list, the pile as a strip, the meter)
  gives way down to a least height in a short window (`stageBand`); a list keeps at least two rows and scrolls inside
  itself (`StageScroll`). The filled button always shows its whole name. The app's page and the leftovers are on the
  stage too (2026-12-07): their bar is one row high and their list takes the rest of the room. Duplicates and the oort offer use the
  stage's own button row. `WindowSizeTests` walks every state (`StageStates.swift`) in a hosted window at 800 by 520,
  960 by 640, 1600 by 1000 and 1400 by 560 and fails when the window's frame changes, a button row or header leaves
  the window, or the middle needs more room than it has. `oortclean-shots <folder> --window-pass` draws them all,
  light and dark, with one sheet per state.
- Apps' tiles fill the stage like the Map and the pile (2026-12-07, replaces rows of squares that grew together and
  filled under half the width with four apps): each tile's area is its square's (section 2), scaled so the tiles cover
  the room. In size order the squarified treemap, strips across or along the room and full rows are tried, and the
  layout whose most stretched tile is the least stretched is drawn; in name or least-used order, full rows that read
  in that order (`AppsTreemap`). A layout is drawn only when every tile in it has the room for its name and size
  (2026-12-08, below) and is never more than four times as long as it is wide. When the room cannot hold that (many
  apps, a small window), full rows run past the room's foot and scroll: the least app's tile as wide as a name needs
  (128 pt), each point of a larger app's side adding 1.25 pt, each row then scaled to the room's width with its tiles'
  areas kept, and the breaks between rows chosen together, as a justified gallery sets its rows, so every row is as
  near 136 pt high (the filling grid's tiles) as it can be and none is lower than a name needs (before, rows were
  closed one by one, about 112 pt high, and every second row came out a few points too low and lost all its names).
  Only a room too small for one row falls back to squares in rows. `oortclean-shots <folder>
  --apps-fill-only` draws 0, 1, 4, 12 and 60 apps, reading, failed, a search with no match and Details with Recently
  removed at the window pass's sizes. Dummy Macs and renders show sample icons, a glyph on a continuous plate in
  palette tints (`SampleAppIcons.swift`); the app shows each app's own icon.
- A review reads in one order, top to bottom: what will happen (the title "Before anything moves", the figure, one
  sentence), the items, and at the bottom, always in view, "Cancel" and the filled button named by what it
  does ("Clean 12.45 GB"). The items scroll, grouped under their rule's name with its folder once (Junk), or under
  their folder (a folder holding one item heads nothing). A tool's own cleanup is not a file: it
  has its own group, "Cleaned by its own tool", whose head says "It cannot be put back" once, and each row has a
  quiet tool glyph, the rule's name ("Unavailable simulators") and the command, in the list's own colours
  (2026-12-07: the sentence above no longer says it too). Junk's sentence is one: "These 8 items rebuild by
  themselves and are deleted for good."; with browser history on the list it is the sentence that this cannot be
  undone (SPEC rule 8); with only a tool's cleanup there is none. When only a
  tool's cleanup runs, the figure counts the tools ("1 tool cleanup", the owner, 2026-12-09) and the button says "Clean"; a tool's row shows
  no size (2026-12-09: from 2026-12-07 it showed its folder's size, which the tool may not free). The done state of
  a run in which only tools ran is "Space freed" with the disk's measured gain when it grew, else "Nothing was freed"
  with no figure, and one sentence that names the tools and what the disk measured ("Go build cache and uv cache ran
  their own cleanups. Measured on the disk before and after, the free space did not grow."); never "Zero KB" and
  never "Nothing on the list could be removed", which stays the words of a clean whose items all failed.
  Duplicates use the stage's one headline (the figure copies take), not a second one of their own.
- One row for every list (2026-12-07, `ItemRow` in `Design/Controls.swift`). A row is one line, so rows never
  overlap at any window size: a leading mark or the app's own icon, a readable name, quiet words beside it, a thin
  share bar to the scale of the list's largest row where sizes differ (more than one row, the largest at least twice
  the smallest), and the size. Quiet words are what the person needs on every row: a reason, what a snapshot holds,
  the command a tool runs, the folder when two rows would read the same. The raw path shows in the same place while
  the pointer is on the row, and whole in the tooltip; the place is always laid out, so nothing moves. A readable name
  (`Model/ReadableName.swift`): a cache named for an app's identifier takes the app's name and icon when Launch
  Services knows the app (no new permission), or a tidy form of the identifier ("com.example.browser" reads
  "Browser"); a build folder takes its project's name without Xcode's hash; an app bundle drops ".app". In a list
  whose rows carry words (what a snapshot holds, why an item stays), every bar of the list is shorter, a quarter of
  the room, so the words keep their figures (2026-12-08, `rowsSpeak`).
- One left edge for the headings of a page (2026-12-08): the Overview's Details, whose first heading is the Map's
  "Whole disk", set "This Mac's disk", the bands and "Recently removed" on the cards' edge (`inset: 0`); Junk and
  Apps, whose headings all stand over boxes, keep them in line with the rows' words. A list that goes on below the stage's middle fades out over 16 pt
  above the button row instead of being cut flat, and ends with 16 pt of room, so at its end nothing of it is faded
  (`StageScroll`). Its scroller runs in the stage's margin, in a 24 pt lane past the list's right edge, never over what
  scrolls; the list keeps the width of the header and the button row (the owner, 2026-12-08: "looks weird that the
  scrollbar is covering it"; the Apps tiles ran under it). The scroller measures 17 pt, overlay or legacy (scroll bars
  always shown), and stays in the lane either way. Every list on the stage scrolls this way: Junk's review,
  Settings, Apps, the Overview's Details (`AppTileNamesTests`).
- The figure rolls its digits when it changes (`numericText` in the app; `RollingText` for the result's count-up).
  Zeros in front of a number are not drawn while it rolls: "38 GB" starts at "0 GB", never "00 GB".
- Every picture is made of the same thing: blocks that stand for real bytes, sized by true size, with continuous
  corners, in the palette's colours and their steps. Overview: the Map. Junk: the pile. Largest, Old and Duplicates:
  the same Map, lit. Apps: the grid. A clean's result: the disk. System Data: its causes (section 7).
- Junk's pile (`Views/JunkPile.swift`): one block per rule that found something, sized by what it frees (the ticked
  bytes, or what was found when nothing is ticked), packed by the Map's squarified layout with an 8 pt gap. Ticked
  blocks first, largest first. Each block names its rule, its figure (Funnel Display 26 pt on a large block) and a
  glyph of the rule's kind. Every block carries its name and figure, at its true size, with no floor (round 2,
  2026-12-05, replaces "Smaller things"): while any block is smaller than a name and a figure need (88 by 52 pt),
  the smallest rule leaves the pile for a strip of chips under it. A chip is a pill with the rule's tone as a dot,
  its name and its figure; as many as fit the width, then one "N more" chip. Pressing a block or a chip opens that
  rule's items with their ticks in place; "Back" (Escape) returns. "N more" opens Review. 2026-12-07: a rule's page
  says its figure once ("4 GB chosen", "chosen of" only when part is chosen) and, where the pile's block stood, shows
  one bar of the rule's items, the chosen part of each in the colour of what goes; the block that repeated the
  rule's name and figure is gone. Review shows the rules once, in its list: no pile strip and no chips above it,
  since each rule's row carries its mark, its bar and its size (one figure, no "4 GB chosen" beside it).
  Rules that are found but not ticked by default, such as the "Downloaded browsers and models" group, are blocks or
  chips in the quiet step like any other unticked rule.
- Empty and calm states are pictures too (`StageCalm`, 2026-12-07): while something is read, the outlines of the
  blocks to come (since 2026-12-08 only where nothing real can stand yet: Junk shows its blocks as each rule is read
  and the Overview its Map as the walk reads it, section 4, "A scan") drawn straight on the box, one wide block on top and a row of smaller ones under it, with one mark
  and one plain line in the wide block; the outlines fill and empty in turn (section 4). An empty or failed state
  has no outlines (2026-12-07, later the same day: with nothing coming they read as boxes inside a box): the mark
  and the line alone, centred on the plain box, which keeps its size so nothing moves when reading ends. No plate
  under the words, so no card on the box. Where the stage had nothing for the headline, it
  says what is happening: "Looking…" in Junk and on the Overview while the first read runs. Before any scan (2026-12-07)
the box says "Press Scan to …" with the tab's mark and no outlines, since nothing is coming until Scan is pressed. Junk reading ("Looking for
  what rebuilds by itself."), nothing left ("Nothing left that rebuilds by itself.", with "Scan again"), the rules
  could not run; the Overview before the disk is read; Apps reading, failing (with "Look again"), with no apps ("No apps in
  Applications.") or no match for a search, the calm block filling the room the tiles would.
- Apps: the tile is a quiet tint and the real icon is large (56 % of the tile's height on a tile with words, less the
  three lines under it, so the tiles of one row have one icon and their names start on one line; 74 % of the shorter
  side on a tile with no words; at most 200 pt). What a tile says follows from its size alone, so tiles of one size look alike: at least
  120 pt high and 128 pt wide, its name and size under the icon; else the icon alone (2026-12-08, the owner: "why do
  only some apps have names"; replaces, from 2026-12-07, a size and no name on tiles 72 to 112 pt high, the name and
  size beside the icon on wide low tiles, and a name shown only when it fit one line). No tile shows a size without
  the room for its name, and the layouts above keep every tile at least that large, so in practice every tile has its
  name and size. Every tile with words stacks the same three lines under its icon, as the filling grid does: the
  name on up to two lines, broken between words, each line whole, then the size, and the lines the name did not take
  at its foot, so its icon sits where its neighbours' do. A name is never cut (the owner, 2026-12-07; before, a
  mid-sized tile cut it to "Harbor Da…"): a name that cannot be set on two whole lines of the tile's room (one word
  wider than it, or more than two lines) leaves its line blank and its size in its place; with 128 pt that is a
  name of three long words or one word of about eighteen letters, and only on the narrowest tiles
  (`AppTileNamesTests`). The size is one line and never wraps. The name is always in the detail line on hover and in
  what VoiceOver reads. `oortclean-shots <folder> --app-tiles-only` draws 36 apps of invented names, one word to
  four, at the least, the default and a wide window, offscreen and hosted with the scroller shown, and prints which
  tiles show a size and no name.
- Apps, the detail line (the owner, 2026-12-09, from mockups): the hovered app's own icon at 16 pt takes the apps
  square's place, chosen over the icon at 20 pt, a square in the icon's main colour and the square itself. The system
  icon as it is, no plate or outline added; a dark icon on the dark ground is drawn as it is. Its plate (macOS insets
  it 12 of 128 on each side) starts on the grid's left edge where the square did, its ink centre is on the name's
  capitals (section 11), the words keep the line's one gap after it and move only by the plate's 1 pt over the
  square, and the row keeps its height. An item in the background that belongs to an app on this Mac shows that
  app's icon, as its block does; a leftover or an item tied to no app keeps its chip, and the Overview, Junk and
  System Data keep their category squares. Decorative to VoiceOver: the name is read (`DetailAppIcon`,
  `DetailLineIconTests`; `oortclean-shots <folder> --detail-icon-only` draws a light, a dark and a colourful invented
  icon hovered, light and dark).
- Apps, the first read of a run (2026-12-08): the apps show by name at once, from their Info.plists, before any size;
  every tile is one size, about 136 pt wide and 136 pt high, as many to a row as fit, in name order, and shows its
  icon, its name on up to two lines (broken between words, each line whole; only a name that cannot fit two lines is
  left out) and under it the size line, its room kept empty until the size is in (the lead, 2026-12-08: a filling
  grid of blank icons and a name or a size but not both read as broken). Each tile's size comes in when that app's
  is final (every part of it sized, the figure the whole read gives it), in the same place, so nothing moves; the
  figure is "Looking…" (a sum so far is not the apps' size) and no tile can be pressed until the read is whole. Then
  the grid settles once into size order, on the glide that moves tiles when the order changes. A read again (Look
  again, Scan, after a removal) keeps the grid it shows until the new read is whole, Details and the quiet buttons
  included. At launch the last read shows at once, with its age as the sentence ("Scanned 2 hours ago.", "Updating."
  while it is read again), as on Junk; a removal pressed on it reads the apps again first. Hover outlines the tile; the detail line under the tiles gives the name, the true size and "Last
  opened" with Spotlight's date only when Spotlight knows it (section 1, "Hover"); with nothing pointed at it is empty,
  its room kept so nothing moves.
- Not built yet, kept for later: glyphs on the Map's own blocks (the legend and the detail line carry them now).
  Junk's rules arriving one by one while the read runs was built on 2026-12-08 (section 4, "A scan").
- Frame budget: measured 2026-12-05 on the M5 Pro MacBook with `oortclean-shots --bench`, which prints a stage table
  after the Map's. The spring for 12 blocks costs 0.002 ms of main-thread time per frame (99th percentile 0.005 ms).
  A whole frame of the pile drawn off screen by SwiftUI (body, layout and drawing with labels) has a median of 1.56 ms
  while it arrives and 1.30 ms while it re-flows; the first frame drawn took 26 ms once (fonts and caches warming),
  not confirmed on a real screen. The Map's figures did not change (2,000 blocks: median 0.03 to 0.53 ms before,
  0.03 to 0.51 ms after; worst 2.18 ms before, 2.06 ms after). Round 2, measured 2026-12-05 the same way: the pile
  arrives at a median of 1.81 to 1.84 ms (first frame 25.4 ms) and re-flows at 0.87 ms (worst 1.08 ms); the disk
  picture rolling with its lens draws at a median of 1.60 to 1.61 ms, worst 2.34 ms after a first frame of 4.7 ms;
  with a wide slice, 1.03 ms, worst 1.59 ms. The Map's rows for 2,000 blocks did not move (median 0.03 to 0.52 ms).
  Round 4 (2026-12-05, the row of blocks with its callout, measured the same way, three runs each against the same
  day's main): the callout case draws at a median of 1.72 to 1.81 ms (main's lens 1.63 to 1.66 ms) and its first frame
  takes 4.86 to 4.89 ms (main 4.66 to 4.83 ms), so the first frame is still over the 4 ms budget, as before; after it,
  worst 2.42 to 2.51 ms. The wide block draws at a median of 1.78 to 1.80 ms, worst 1.97 to 2.01 ms (main 1.03 to
  1.06 ms, worst 1.60 to 1.64 ms): its "+N" rolls its digits now. The fills are one Canvas; the first frame's cost is
  not confirmed on a real screen.
- The offscreen films (`oortclean-shots <folder> --stage-only`): `film-pile-arrive`, `film-tab-change` and
  `film-sidebar` from this Mac's read, renamed; `film-clean-big`, `film-clean-small`, `film-moved-*` and
  `film-freeing-*`, light and dark, each one dummy Mac from the pile to the result, so the plan, the moved figure,
  the gain and the sidebar are one chain (`--clean-films-only` draws only these, and the `size-min-*` and
  `size-1600-*` renders, reading nothing from this Mac). All drawn by the same code the app plays (`StageFilm`).
- One chain of figures (round 2): the plan's figure, the moved figure, what the disk gained and the Junk figure in
  the sidebar are the same number. The Junk model drops what a clean moved from its report and its ticks the moment
  the clean finishes, so the headline, the Clean button and the sidebar drop at once, not at the next scan
  (`JunkModelTests.theTotalDropsTheMomentTheCleanFinishes`, `StageSceneTests.theFiguresAreOneChain`).

## 9. Interaction rules

Written 2026-12-05, after the owner met basic interaction faults by hand ("clicking anywhere here should tick and
untick, these are so basic ux rules"). Every screen follows the conventions a Mac person expects; where a choice is a
judgement call, the conventional Mac behaviour wins. `InteractionTests.swift` fails when a rule below is broken.

### Rows with a tick

- The whole row is the target, edge to edge and full height, the empty space between the text and the size
  included: a `TickRow` (`Design/TickRow.swift`), never a checkbox beside text. Every list with ticks uses it: a Junk
  rule's items and its tool, the Review list, an app's parts, leftovers, duplicates, Settings' switches (a `TickRow`
  with its switch at the row's end, section 10).
- The row shows a quiet plate on hover (8 pt continuous corners, 8 pt in from the box so it is concentric with the
  box's 16 pt corner), darkens while pressed, and its tick fades and grows in. The row's text never moves: a row's
  press is the plate (`PressLook.fill`), not the 3 % give of a button.
- A row that cannot be ticked (kept, in use, on the deny list, frees nothing) draws no plate and no press, and says
  why on hover and to VoiceOver. A row that can be ticked shows its whole path on hover.
- Space ticks the focused row, Up and Down move the focus, Shift with a click or an arrow gives the rows passed the
  anchor row's state, Command-A (Edit > Select All) ticks every row of the list that can be ticked. The focus ring (2 pt,
  the press colour, continuous corners) shows when the keyboard moved the focus, not after a click.
- VoiceOver reads the row as one checkbox: its name, reason, place and size, and ticked, not ticked or partly ticked.
- A path in a row is text, never a second target. "Show in Finder", "Copy Path", "Tick" or "Untick" and the row's
  own choices ("Keep This Copy Instead") are in its context menu; a folder that only shares an app's name also has a
  quiet "Show in Finder" at the row's end.
- A group's header keeps its own tick (a full control, 28 by 28 pt), which ticks the whole group and shows a mixed
  state; the rest of the header opens the group. A removed app's row in Apps is such a header: its tick ticks every
  part of that app, the rest of the row shows its parts.
- The headline figure and the filled button's figure roll their digits as ticks change.

### The window

- The close, minimise and zoom buttons sit inside the sidebar's panel, 12 pt from its top and left edges (the owner,
  2026-12-05: "the traffic lights should be inside the inner thing"). They are the system's own buttons, moved
  (`TrafficLights` in `WindowShell.swift`), put back each time AppKit lays them out again (a resize, a key change, full
  screen, an appearance change, a title change); they mirror in a right-to-left layout. A move AppKit makes is answered
  at once and again when AppKit's pass has returned: a title change runs AppKit's placing after ours, and on macOS 27.2
  it left the zoom button 11 pt higher than the others on the window's first show. The title bar is only the panel's
  top strip, so a click at the stage's top reaches the page. `WindowButtonsInsideThePanel` reads their frames in a
  hosted window at the least and default sizes; `WindowButtonsAfterATitleAndAShow` after a title change, a first show
  and a re-open.

### Keyboard and the menu bar

- Escape goes back one layer in the shown tab, whatever has the focus: the exact list to where it came from, System
  Data or a rule to the Map or the pile, a zoomed Map up one level, duplicates, the offer, an app's page or leftovers
  to their stage, a search to empty, Details to the simple page. At a tab's top layer and during a clean it does
  nothing. Settings is one layer over the tab it was opened from: Escape leaves it. It is one Back for the window (`AppModel.back()`, `AppCommands.swift`), also View > Back (Command-[); no
  view binds Escape itself, so two bindings never compete.
- The card of the first open (section 7) binds its own keys while it is up, when the window's Back is off: Return
  is "Allow full access" ("Open again" in the waiting state once it shows); Escape is "Back" in the waiting state and
  "Not now" on a card opened again; at the first open Escape does nothing, since one of the two choices is the way
  in. The app under the card takes no key, click or VoiceOver focus; the veil's top band moves the window.
- Return presses the stage's filled button (`FilledButton`), except Junk's and the Overview's Clean, which remove at
  once with no list before them (the owner's one-press clean of PR 37). Every other filled button that removes opens
  the exact list first, whose own button Return presses.
- The menu bar (`AppMenu`): Settings (Command-comma, opens the Settings place, section 10), Hide, Hide Others, Quit; Undo, Redo, Cut, Copy, Paste, Select All
  (Command-A ticks a list), Find (Command-F, Apps' search, opening Details); View: the four tabs (Command-1 to 4, the
  same as a press on the sidebar), Back (Command-[), Scan Again (Command-R), Enter Full Screen (Control-Command-F);
  Window: Minimize, Zoom, Close (Command-W), Bring All to Front; Help last. An item that does not apply is off. No key
  removes anything by itself: Delete in the Map goes up a level.

### The menu bar part's panel

- Written 2026-12-07 (the owner: "we should use a custom not native illustrated menu similar to oort drive"). The
  menu bar part's `NSMenu` is replaced by a panel oort clean draws in a popover, in the look of oort's own menu bar
  popover: tonal boxes 8 pt from the edge and from each other, 12 pt continuous corners (the popover's 20 less 8),
  12 pt inside a box. AppKit and Core Graphics only; the menu bar part has no view framework (`docs/MENU-BAR.md`,
  "The panel").
- The readings are drawn: the disk leads as the pie of the app's icon (the accent, the free slice in the icon's light
  tone with a constant gap), memory, CPU and battery are rings in the bars' blue round their marks, the network is its mark.
  The figures are text beside the drawings, in tabular digits. The marks are the set's: `memory`, `battery` and
  `network` were drawn for it, with `chip`, `clean` and `arrow-right`.
- The Junk line is the panel's one filled button when something can go, a quiet band otherwise. The foot holds three
  quiet buttons. Readings take no pointer and draw no hover. Hover, press and focus follow this section's rules.
- Keyboard: Tab, Shift-Tab and the arrows move between the actions, Return or Space presses, Escape closes,
  Command-comma opens Settings, Command-Q quits. `MenuPanelTests` checks the rows for each reading, the keyboard,
  VoiceOver's names and that a figure never moves a piece; `MenuPanelLookTests` that its colours and marks are the
  app's.

### Hover

- Nothing floats over the thing it describes. A picture's block pointed at is outlined inside its edge and the detail
  line under the picture tells about it (section 1, "Hover"). `HoverTellsInTheDetailLine` in `InteractionTests.swift`
  and `HoverPath` in `MapHitTests.swift` check the words, VoiceOver's reading and that the page hears of a block only
  when it changes; `WindowSizeTests` checks that pointing moves nothing.

### Targets, feedback and text

- Every pressable thing shows hover, press and disabled states. A row that opens something (a rule's header, a
  held clean) is a `PlateButton`: the whole row, the same plate as a tick row. The sidebar's rows show a quiet plate on
  hover. The pointer stays the arrow everywhere, as on the Mac's own controls.
- No target under 24 pt for the pointer: the trail's steps are 24 pt high, the views' segments 24 pt in a 30 pt
  track.
- The stage's header and the band above it are the window's title bar: a drag moves the window and a double click
  does what System Settings says (zoom, minimise or nothing) (`WindowDrag.swift`). Its words take no press.
- A name or a path cut short shows whole on hover (`ItemRow`, the lists' cells, the keep list), with the system's
  plain tooltip. Paths truncate at the head, so the last component stays. A block's description is never a tooltip:
  it is the detail line's.
- In a view's list a double click shows the file in the Finder; its context menu has Quick Look, Show in Finder and
  Copy Path, and Never Touch This. A block of the Map has the same items after "Remove" (section 1, The Map). A
  double click does nothing else anywhere.
- A put-back that leaves something held says so in the stage, in Junk as in the Overview and Apps.

## 10. Settings

Built 2026-12-05 (SPEC section 9). The owner asked for Settings "same place as in oort same style". What was taken
from oort, in words: Settings is a place of the sidebar, alone at the panel's foot under the places, set apart by
the room between them, and the selection slides to it like to any row; the page is a column of named sections, each
a heading with its glyph, over one tonal plate with no outline, shadow or
lines; rows keep one rhythm; a switch ends on the plate's right edge; one short clause in the secondary colour
under a row only where it carries a promise or a caution; a quiet capsule on the heading's line for the section's one action. What
stays oort clean's own: the tokens of this file, continuous corners on every plate (oort draws its Settings plates
with circular corners; the corner rule here has no such exception), the stage's header instead of a big title, and
"Reset to defaults" as the heading's capsule.

- The row: Settings' mark (`settings`, two sliders) on a squircle of `Palette.graphite` (section 2), at the sidebar's foot,
  `Space.xs` above the panel's edge. The Dev build's marks sit above it.
- The page uses the stage's header: "Settings" alone, no figure and no sentence (2026-12-07: the sentence explained the
  page; each row's control shows its own state). It has no button row (`Stage` drops it when
  a page gives neither quiet nor filled controls), so the list scrolls inside the stage from under the header to
  24 pt above the window's foot. The column is at most `Size.column` (880 pt) wide, from the stage's left edge; a wide
  window keeps the plates at a reading measure.
- A section (`SettingsGroup`), from 2026-12-07: the glyph, 18 pt in the secondary colour, its ink on the plate's left
  edge, which is also the stage title's edge; the heading (15 pt semibold) 8 pt after it; "Reset to defaults" is a
  quiet button at the heading's end, off while every choice of the section is at its default. 12 pt from the heading
  to its plate, 32 pt between sections. The plate is `Box`: `Palette.box`, 16 pt continuous corners, 16 pt side
  padding. No card inside a plate and no lines in it.
- Each setting is one row with its control at its end. A short clause under the name only where the row carries a
  promise or a caution the name and the control cannot show ("They can be put back until then.", "Off deletes the
  saved Map.", "Nothing is cleaned until you press Clean."). A value that is a state, not a choice, sits at the row's
  end in the secondary colour ("Only what rebuilds by itself", "Follows Reduce Motion in System Settings", the
  version).
- A switch row is a `TickRow` with `switchStyle`: the whole row, name and clause included, is the target, with the
  row's hover plate, press, keyboard (Space) and VoiceOver ("on", "off"); its context menu says "Turn On" or "Turn
  Off". The switch is a 40 by 24 pt pill with a 20 pt circle (the corner rule's allowed exception), the press colour
  when on, the off edge colour at 60 % when off. It slides 240 ms on the ease-out curve; with Reduce Motion it switches
  at once.
- The switch is in the middle of the row's plate, 8 pt from its right edge, with the same room over and under it and
  never less than 8 pt (`SwitchRowLayout` in `TickRow.swift`; the owner, 2026-12-08: "why isnt it in the middle"). The
  words are centred by their ink, from the first line's capitals to the last line's baseline, as a picture beside a
  block of lines is (section 11), with at least 4 pt over and under their box as in a tick row. The plate is at least
  40 pt high, in whole points: a row of one line is 40 pt with 8 pt over and under the switch, a row with a clause
  42 pt with 9 pt. The switch is not a mark on the first line's capitals; first it sat there and came to 0.42 pt of
  the plate's top, then with 8 pt over it, it sat high in a row with a clause. `SwitchRoomInThePlate` measures every
  switch row at 2x; `--settings-only` draws a hovered row of each kind at 2x (`settings-switch-hover-*`).
- A fact row (`SettingsFactRow`): the name, a clause under it where one is needed, and its controls or value at the
  row's end. At least a row (36 pt) high, rows 4 pt apart. A name alone keeps its own width; a name with a clause
  keeps at least 200 pt. Where that does not fit beside the controls, the controls go under the words, so neither is
  squeezed (Old means at 800 by 520).
- A choice among a few values (Settings' sizes and age, the Overview's views, the look) is the `Segments` control: a pill track with the
  chosen value on a raised pill that slides on the ease-out curve. On a plate the track is the text colour at 7 %, a
  step darker than the plate.
- Cleaning's "What Junk ticks by default" is a `PlateButton` row with the choice as it stands at its end ("Only what
  rebuilds by itself", or how many rules were changed) and a chevron that turns as it opens, one step away, so the
  page opens simple. Open, the rules are tick rows (`TickRow`, the tick at the start) under their group's name in the
  secondary colour, each with why it comes back, and "Changed" in the press colour at its end where the person's
  choice differs from the rules' (always laid out, so nothing moves). A rule that is never ticked by default draws no
  plate and says why in its line and on hover.
- Held now (Cleaning, while something is held): one `ItemRow` with the clock mark, how many cleans, the amount and
  "Free now". It counts only what can be put back. What could not finish deleting has its own `ItemRow` under it
  (2026-12-07): the attention mark, "Could not finish deleting", "cannot be put back", the amount and "Free now", which
  tries those deletes again and frees nothing held.
- Never touch: each list is its name and the one clause it promises, its entries as one-line `ItemRow`s (the folder
  or file mark, the entry's name, its folder in the secondary colour, the whole path on hover, "Remove" at the end),
  and last a drop well: a row with a dashed 1 pt outline, continuous 8 pt corners, the folder-add mark and "Add a file
  or folder" or "Add a folder" in the press colour. The well is the empty state and the one action: a press opens the
  open panel; hover lifts it to the hover plate. Files and folders dropped anywhere on the list are added; while
  something is over it, a 2 pt outline in the press colour with continuous 8 pt corners shows around the list. Off
  screen the drop target is not drawn.
- Access: Full Disk Access and each folder macOS asks about are `ItemRow`s with their marks (the drive, the desktop,
  documents and download marks). Allowed or on is a check in the safe colour; any other state is its words in the
  secondary colour ("Off", "Not allowed", "Not asked yet", "Not looked at"), with the one button that changes it:
  "Open System Settings" or "Change" for Full Disk Access, "Allow in System Settings" for a refused folder. Off, the
  Full Disk Access row says "Part of the disk is not looked at".
- Order, simple first: Cleaning, Never touch, Access, then Files, Scanning, Appearance, Agents, oort, About.
- Renders: `oortclean-shots <folder> --settings-only` draws the place at 800 by 520, 960 by 640 and 1600 by 1000, light
  and dark, scrolled to each section (off screen the page is drawn from that section down), and Cleaning with the
  rules open, with something held, Never touch with entries, and Access with one folder and with every folder
  refused. `docs/shots/settings-light.png`, `settings-dark.png`,
  `settings-rules-dark.png`, `settings-files-800-light.png`, `settings-never-light.png`, `settings-access-dark.png`.


## 11. Marks beside text

A rule of the oort suite. Anything that sits in a row with text (a mark of the icon set, a state coin, a tick box, a
swatch, a chevron, a switch, an app's icon, a bar beside its figure) is centred on the middle of the capitals of the
text's first line: its ink centre is half the font's cap height above the baseline, within half a point, measured on
the render at 2x. Not on the line box, not on the x-height, not by eye, never with an offset at the call site.
The one exception: a Settings switch sits in the middle of its row and its words are centred by their ink beside it
(section 10).

### Why it goes wrong

The numbers are the system font's at 13 pt, read from `NSFont` on macOS 27.2: ascender 12.57, descender 2.74, cap
height 9.16, so the capitals' middle is 4.58 above the baseline. SwiftUI lays a 13 pt line out 16 high.

- `HStack(alignment: .firstTextBaseline)` puts a view that holds no text with its bottom on the baseline (Apple's
  documentation of `VerticalAlignment.firstTextBaseline`: "The guide aligns with the bottom of a view that contains no
  text"). A system symbol carries its own baseline, so it sat right; a mark of the set does not. `Icon` lays out the
  text's size high (13), so its centre was 6.5 above the baseline: 1.92 pt above the capitals' middle. That is the
  attention coin beside "Made by Apple. oort clean leaves Apple's apps alone.", measured at -1.92 pt.
- `HStack(alignment: .center)` centres the mark on the line box. The box is taller below the capitals than above
  them, so the capitals sit 0.33 pt above the box's middle at 13 pt and 0.72 pt at 28 pt; with the pixel grid it read
  as 0.42 pt in the sidebar. Centring a label in a button or a chip by its box has the same error.
- A mark whose ink is not centred on its grid is not centred by its frame. 19 of the 49 marks are off down or up, up to
  1.25 grid units (`clean`, `sleep`): 0.94 pt beside 13 pt text.
- A centred box of two lines put the mark between the lines, and a size at a row's end between them too.
- AppKit's string drawing put the menu panel's words 0.42 pt under the middle of their pieces: the box was centred,
  and the baseline then snapped to the next half point down.

### The one mechanism

`MarkBesideText` (`Sources/OortCleanMenu/MarkBesideText.swift`, Core Graphics and Core Text only) holds the numbers:
the cap middle from the font (`CTFontGetCapHeight / 2`), the gap by text size, the mark's square and the square that
centres a mark's ink on a line. The app's SwiftUI views (`Sources/OortCleanUI/Design/MarkText.swift`) and the menu
bar panel (AppKit) all place marks with it.

- `MarkText(mark, face) { words }`: the mark and its words. The row is an `HStack` on the first baseline; the mark's
  guide for that baseline is its centre plus the face's cap middle, so its centre lands on the capitals' middle
  whatever the line box. The mark is laid out the text's size high, so a line with a mark and a line without one have
  the same height and baseline: a mark appearing moves nothing. When the words wrap, the mark stays with the first
  line.
- `TextLine(face) { ... }`: a line that mixes texts and marks (a size at the end, a chevron); texts of two
  sizes on it (a figure and its caption) share the baseline. `.markBeside(face)` places a mark inside it.
- `MarkBlock(face) { picture } words: { two lines }`: a picture that stands for a block of lines (a tile's app icon
  beside a name and what it is, a file's kind beside its name and folder) is centred on the block's ink, from the
  first line's capitals to the last line's baseline.
- `.capsCentred(face, height:)`: a label in a button, a chip or a sidebar row has its capitals, not its box, on the
  shape's middle.
- `Icon` centres its ink in its frame, down as well as across; `OortIcon.image` does the same for AppKit.
- `TextFace` names the face: its size, weight and whether it is the display face. The font, the cap middle and the gap
  all come from it. The gap from a mark's ink to its words is 4 pt under 13 pt text, 8 pt from 13 to under 20, 12
  from 20. A chevron is drawn for text two points smaller than its line.
- The menu panel (`PanelDrawing.line`, `lines`) sets a line's baseline at the centre plus the cap middle, on the
  half point, and draws each mark in `MarkBesideText.markRect`, its ink on the same centre.

### How it is held

- `Tests/OortCleanUITests/AlignmentRuleTests.swift` reads the source: an `Icon(` outside the component says
  `// alone:` and why (a glyph in a tick box, a tile's picture above its words, a glyph on its plate); every
  `MarkGlyph` is placed by `.markBeside`, `MarkText`, `MarkBlock` or `RowMark`; no `.offset(y:` or baseline offset
  outside three named uses; no `HStack(alignment: .center)` or `.top` outside four named stacks with no mark beside
  text; no one-sided vertical padding on a mark; every panel mark through `markRect`.
- `Tests/OortCleanDevTests/MarkTextTests.swift` measures ink: every mark of the set at every face the app uses, drawn
  through `MarkText` beside "Hxg" at 2x, within 0.5 pt of the H's middle, and the gap the token plus the H's side
  bearing within 0.75 pt (two edges, each read to the half point); a line with and without a mark at the same height and baseline; a figure and its caption on one baseline;
  and the real rows of twelve dummy states, light and dark.
- `oortclean-shots <folder> --align-only` measures every mark the probe sees in every state, light and dark, at the
  four window sizes, and writes `align/measure.tsv`; `--align-compare <before> <after>` measures the same marks on an
  older set of renders and lists every render whose pixels changed; `--align-panel` measures the AppKit panel. The
  lists of the Overview's views use the shared row, so `--align-only` measures them.

Known limits of the measurement: the baseline is read as the row most columns of ink end on, so a line of only round
glyphs ("8%") reads up to 1.7 pt off and is checked by eye; rows cut by a scroll edge are not read.

# oort clean: how it looks and moves

Written 2026-12-04. The rules every screen follows. The values live in `Sources/OortCleanUI/Design/Tokens.swift`;
this file says why and when. A later screen that breaks a rule here changes this file in the same pull request.

## 1. Visuals per tab

The app is visual where a picture says more than a list, and only there. Each tab gets the picture that fits it.

| Tab | Visual | State |
|---|---|---|
| Overview | The Map: a squarified treemap of the disk's used space | Built |
| Junk | No map. A few tiles, one per group of rules, each with a size bar in the can-go colour to the scale of the largest; "Review" shows every item with its tick and its reason | Built |
| Files | The same Map, drawn only inside the folders the person chose, with "Keep in oort" beside it (SPEC section 7: the oort offer appears only next to a person's own files) | Built |
| Apps | An icon grid, each tile sized by the app's true size (the app plus its data), largest first; pressing a tile opens the app's page in the pane | Built |

### The Map

- Bigger block, more space. Free space is not drawn; the header says how much is free.
- One colour per category (section 2, Colour). What can go is orange wherever it sits. What a clean moved and holds
  for undo is a lighter step of that orange. What no app can see inside is hatched. No gradient, no shading, no 3D.
- Children inside a block are a lighter or darker step of their parent's colour, alternating with depth. A block
  keeps its colour when the Map zooms, because the step comes from its depth from the whole disk, not from the zoom.
- At least two levels show at once. A block draws its children only when its label fits above them, so no block is
  left without a name. A folder that is nearly all one folder is drawn as one block named for both.
- Labels only where they fit whole: the name (truncated with an ellipsis) and the size with tabular digits. Below
  42 pt of height only the size shows; below 24 pt, nothing. A label is never clipped.
- Press a block to go inside the block one level under the current one that holds it. The trail above the Map, the
  Escape key, a swipe right and the mouse's back button go back. Arrow keys move between blocks, Return goes in.
- Hover shows a card with the name, the size, the kind and where to deal with it.
- What can go stays visible at any scale (decided 2026-12-04, without lying about size). An orange block is drawn to
  scale when it is big enough to draw. When it is too small or too deep for the Map to draw (1.24 GB on a 2 TB disk,
  for example), the smallest drawn block that holds it carries the orange mark: an 8 pt square with continuous
  corners, 6 pt in from the block's top right corner. The mark is not to scale and never claims to be; the block's
  label keeps its true size, and the header and the Clean button give the true figure of what can go. Zooming in
  turns the mark into the orange block it stands for. `MapLayoutEngine` sets it (`PlacedBlock.mark`), and
  `InstantMapTests` checks that what can go is always either drawn or marked.
- At launch the Map saved by the last scan is drawn at once, in the first frame, with no motion, and the header says
  quietly "From the scan of 14:02. Updating." When the fresh scan arrives, blocks ease to their new sizes in place;
  sibling order holds, so nothing re-sorts. A first-ever scan shows the top folders as they are found, biggest first.
  Changes on disk while the app runs reflow the Map. Nothing is ever cleaned from the saved Map: Junk plans only from
  its own fresh read.
- Every block one or two levels under the focus is a VoiceOver element with its name and size; pressing it goes in.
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
| unseen | #8A8D94 with a hatch | same | #1D1D1F | what no app can see inside |

- These fill Map blocks, bar parts and legend swatches only. Never a text colour, a box ground or a button. The one
  filled button of a screen stays `Palette.press`.
- A category keeps its colour everywhere. Legends list them in the table's order.
- Children are a step lighter or darker than their parent (16 % toward white or black). The step goes lighter when
  the label still reaches 4.5:1 there, darker otherwise.
- The label colour on every fill and step is white or #1D1D1F, whichever has more contrast, and it is at least 4.5:1.
  `CategoryTests` computes it for every fill and step in light and dark.
- In Apps every tile is filled with categoryApps, with white labels. The tile's side grows with the square root of
  the true size, between 64 and 168 pt, so its area follows the size; the icon is the app's own.
- In Junk the size bars and the rows that leave after a clean use canGo. In the freeing moment the orange blocks
  leave and their space becomes free space.
- No other colour is added without the owner.

## 3. Corners

- Corners are continuous (Apple's continuous corner curve) everywhere, except pills and circles. Decided by the
  owner on 2026-12-04.
- SwiftUI: `RoundedRectangle(cornerRadius:style: .continuous)`. Core Animation: `cornerCurve = .continuous` on
  every layer with a corner radius. Core Graphics: `blockPath` or `addBlock` in `MapRenderer.swift`, which use the
  system's own continuous shape.
- A picture of a piece of macOS keeps macOS's own shapes (the owner's exception, AGENTS.md). The first-launch
  screen's picture of the Full Disk Access row (`SettingsRowPicture` in `AccessView.swift`) is the one in the app; its
  box is still continuous, and its switch is a pill and a circle.
- Nested corners are concentric: an inner radius is the outer radius minus the inset. The Map's radii are 10, 6 and
  2 pt with a 4 pt inset.
- A corner never exceeds half the shorter side, also while a block animates between sizes.
- `MapTests.cornersAreContinuous` fails on a circular rounded rectangle, a Core Graphics rounded rect (use
  `blockPath`), or a layer corner radius in a file that sets no continuous curve.
- Cost: on the Map's layers the corner curve is drawn by the GPU; the main thread's work per frame does not depend
  on it. The still drawer uses the system's continuous shape for every block; it serves the renders only, so its
  cost is outside the frame budget. No block falls back to a circular corner.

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
  after the first; children follow their top block.
- Labels: a new figure cross-fades in 200 ms on the GPU, never switches at once. A label shows only on a block whose
  size is within 10 % of its size at rest (gone past 30 %), so the labels of a parent and the children growing out of
  it never meet mid-zoom.
- Draw order is set by each layer's `zPosition` (level, then blocks that leave under blocks that stay), so a new
  layout adds and removes only the layers that changed.
- Apps: a removal shows the app's tile above the exact list; when the items move, the tile folds to its centre and
  fades on a spring with no bounce (280 ms), and the result is a state of the pane. Tiles that come or go when the
  list is read again grow from or shrink to their centre. With Reduce Motion they fade.
- The first-launch screen changes between its choice and its waiting state as states of one pane, with the reveal
  (a glide, or a fade with Reduce Motion), and fades into the app when the choice is made. Its waiting dot breathes
  in opacity only, 0.9 s each way, the one repeating motion in the app; it is still with Reduce Motion.
- Reduce Motion: nothing moves or resizes. The old picture fades out over the new one in 200 ms. Figures change in
  place with a fade, and still end on the exact number.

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
the pane, never an element on top.** No card, popup, sheet or dimming for a clean's review or result. The structure is
CleanMyMac's (the content area itself becomes the result, the sidebar stays, a quiet action at the lower left and
"Done" at the lower right); the look is oort's: no gradient, no 3D art, no exclamation mark.

- One pane changes state in place. In the Overview the Map stays the same view through every state, 240 pt high
  beside the list or the result, so its own motion carries the moment. Junk shows the same states without the Map.
- Review (the exact list, SPEC rule 7): "Clean 38 GB" as the figure, one sentence, the list with an orange swatch on
  each item, Cancel at the lower left (Escape), the Clean button at the lower right. The Map above shows the orange
  blocks that will go. A pane, not a sheet: the list needs the Map beside it, and nothing about it is modal.
- Moving: the Map folds the orange blocks into the held block (section 4).
- Moved, with the question of SPEC rule 8 as two choices in the pane: title "Moved to Recently removed", the moved
  figure rolled up, one line ("214 items are held and can be put back. Keep them for 7 days, or free the space
  now?"), "See what was moved" and "Put back" at the lower left, "Free the space now" and "Keep for 7 days" at the
  lower right.
- Freeing: the held block empties in place (it fades out over about 120 ms while it keeps its room, so the room
  reads as free space), then the rest of the Map closes over the room on the usual springs.
- Freed: title "Space freed", the one big figure (Funnel Display, 40 pt, tabular digits) rolls up digit by digit to
  what the volume gained, read from the disk before and after, never rounded up. Under it the volume's bar: used
  space, the part just given back in orange shrinking into free space as the figure rolls (drawn at least 8 pt wide,
  the same rule as the mark), "Free before" and "Free now" with the true figures, "Free now" rolling. One calm line:
  what the disk gained and how many items were deleted for good. A difference from the list's figure is said in one
  more line. "See what was removed" at the lower left, one filled "Done" at the lower right, which returns to the
  fresh Map.
- It settles with one finishing touch, a check that settles in beside the title when the figure has rolled, and on
  a trackpad that supports it one haptic tap (`NSHapticFeedbackManager`, `.levelChange`). No sound by default.
- Put back from the pane or from Recently removed: the Map unfolds the held block, the reverse of the clean.
- Compared on 2026-12-04, offscreen: the Map above the figure (chosen: it keeps the Map as the reward and fits the
  660 pt window without scrolling), the figure alone after the Map makes way (a jump when the Map leaves, an empty
  pane), and the result in place of the Map's header over the full Map (it does not fit the window). The other two
  are kept outside the repository for the owner.

## 6. Serious and fun

The app is a serious tool that is a pleasure to use, like a well-made instrument.

- The fun is in motion, timing, touch and small details: springs that settle, digits that roll, a press state on
  every pill button (it gives by 3 % for 100 ms; checkboxes next), hover that lightens a block, blocks that arrive
  biggest first during a first scan, orange that folds into the held block and comes back out of it.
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
- The simple figure equals the detailed total. Files' headline ("in files you have not opened in a year") is the
  total of the "Old" list, and the list says its total (`FilesModelTests.theHeadlineEqualsTheOldListsTotal`).
- The reveal follows section 4: springs under 300 ms, a fade with Reduce Motion.

Overview, by default (18 words in `docs/shots/overview-light.png`): the free space and the disk's size, one
sentence ("1.19 GB can go without losing anything." in that render), the filled Clean button and a quiet "Details", over the Map.
The trail shows only once the Map is inside a block. Details adds "Scan again", the trail's hint, the legend with
the sentence about the orange mark, the line offering oort next to the person's own files, the disk's bar with the
remainder and the sentence about Storage settings, and the four bands with the Full Disk Access offer.

Junk, by default (23 words in `docs/shots/junk-light.png`): the figure that can go, one sentence ("Only what
rebuilds by itself is ticked."), the filled Clean button, a quiet "Review", and at most three tiles, the rest summed
into a tile "Other". The tiles' figures add up to the Clean button's figure (`JunkModelTests`). "Review" shows the
figure as "chosen of ... found", the tools that run their own cleanup, every item with its tick and its reason,
Recently removed and "Scan again". The Clean button shows the exact list at either level.

Files, by default (32 words in the sample render `docs/shots/files-simple-light.png`): the headline figure and its
line, the chosen folders as quiet labels, the Map, "Keep these in oort instead" (quiet) and "Review" (filled), with
"Details" at the top right. Details holds the largest and old list, the folders with "Choose a folder", Full Disk
Access and Recently removed. With a selection the filled button becomes "Remove", which shows the exact list first.
A quiet "Duplicates" at the lower left (added 2026-12-04, one more word than that count) turns the pane into the
duplicates state: the figure copies take, one sentence, the groups with "Keeps" on the copy that stays and a tick on
each other copy, "Back" at the lower left and "Remove" with the true gain at the lower right
(`docs/shots/files-duplicates-ticked-light.png`, `files-duplicates-review-dark.png`).

Apps, by default (21 words in `docs/shots/apps-simple-light.png`, 24 with leftovers in `apps-simple-dark.png`): the
figure of every app with what belongs to it, "in 18 apps", one sentence ("Each app is sized with what belongs to it.
Press one to see its parts."), the filled "Review leftovers" when removed apps left something, a quiet "Details",
over the grid. The tiles add up to the figure. Details adds search, the order (largest, name, least used), what was
not looked at with the Full Disk Access offer, Recently removed and "Look again". Pressing an app opens its page in
the same pane: what it is, each part with its tick, its size and the evidence in a few words, "Back" and "Remove".

The first-launch choice (SPEC section 8; 57 words in `docs/shots/access-choice-light.png`): the title "Let oort clean
see your disk", one sentence (nothing leaves this Mac, nothing is removed until you press a button), and two boxes
of equal weight side by side, each with a picture, a name, one or two lines and a quiet button: "Allow full access"
and "Ask me folder by folder". Neither is filled, because neither is the default. When it is opened again later,
"Not now" closes it, and after a refusal the second box offers to allow that folder in System Settings
(`access-again-dark.png`). The waiting state (34 words in `access-waiting-dark.png`, 43 with the relaunch line in
`access-relaunch-light.png`): "Turn on full access", the two steps with the row picture, "Waiting for full access"
with the dot, "Back" and "Open System Settings"; "Open again" is the one filled button, and only once the relaunch
line shows. Under the Map, while part of the disk is not looked at: one line ("Documents and the hatched part are
not looked at.") and a quiet "See more" that returns to the choice; while macOS asks, the line names the folder it
asks about. In a test guest the same screens are in `docs/shots/guest-first-*.png`.

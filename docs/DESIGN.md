# oort clean: how it looks and moves

Written 2026-12-04. The rules every screen follows. The values live in `Sources/OortCleanUI/Design/Tokens.swift`;
this file says why and when. A later screen that breaks a rule here changes this file in the same pull request.

## 1. Visuals per tab

The app is visual where a picture says more than a list, and only there. Each tab gets the picture that fits it.

| Tab | Visual | State |
|---|---|---|
| Overview | The Map: a squarified treemap of the disk's used space | Built |
| Junk | No map. A list of groups, each with a thin size bar in the can-go colour, to the scale of the largest group | Built |
| Files | The same Map, drawn only inside the person's own files, with "Keep in oort" on a block (SPEC section 7: the oort offer appears only next to a person's own files) | Proposed |
| Apps | An icon grid, each tile sized by the app's true size (the app plus its data), largest first | Proposed |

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
- Every block one or two levels under the focus is a VoiceOver element with its name and size; pressing it goes in.
- The list of bands from the Overview stays below the Map. It holds the remainder, the Full Disk Access offer and
  the sentence about Storage settings.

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
- In Junk the size bars and the rows that leave after a clean use canGo. In the freeing moment the orange blocks
  leave and their space becomes free space.
- No other colour is added without the owner.

## 3. Corners

- Corners are continuous (Apple's continuous corner curve) everywhere, except pills and circles. Decided by the
  owner on 2026-12-04.
- SwiftUI: `RoundedRectangle(cornerRadius:style: .continuous)`. Core Animation: `cornerCurve = .continuous` on
  every layer with a corner radius. Core Graphics: `blockPath` or `addBlock` in `MapRenderer.swift`, which use the
  system's own continuous shape.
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
- Data changes (a scan, a clean, a put-back): blocks that go shrink to their centre and fade; blocks that come grow
  out of their centre; the rest reflow. A put-back is the clean in reverse.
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
- On a real screen: `defaults write com.oortclean.app OortCleanFrameLog -bool YES`, then each transition writes one
  line to the log (category `frames`): frames, frame interval median, 99th percentile and worst, main-thread time
  per frame, and frames that took more than 1.5 intervals. Read with
  `log show --last 5m --predicate 'subsystem == "com.oortclean.app" AND category == "frames"'`.
- To film a transition, `defaults write com.oortclean.app OortCleanSlowMotion -float 10` plays the Map's motion ten
  times slower. Frame times are read at normal speed.

## 5. The freeing moment

Freeing the space is the reward, not a notice.

- The true number is the centre: what the volume gained, read from the disk before and after. Never rounded up.
  A figure that rolls always ends on the exact figure of the report.
- The cleaned blocks leave the Map: at a clean they shrink into the held block; at "Free the space now" the held
  block shrinks away and the rest grows into the room. In Junk, the rows that went leave and the totals roll.
- The figure rolls up digit by digit, every column with tabular width, the rightmost first, in 280 ms. The free
  space rolls from before to after with it.
- It settles with one finishing touch: a check appears, and on a trackpad that supports it one haptic tap
  (`NSHapticFeedbackManager`, `.levelChange`). No sound by default.
- It holds nobody up. The card sits over the top of the page without dimming it, its Done button works from the
  first frame, and the page around it stays usable.

## 6. Serious and fun

The app is a serious tool that is a pleasure to use, like a well-made instrument.

- The fun is in motion, timing, touch and small details: springs that settle, digits that roll, a press state on
  every pill button (it gives by 3 % for 100 ms; checkboxes next), hover that lightens a block, blocks that grow into place when a scan
  finishes. The scanner reports at the end of a scan today; the Map already takes partial trees, so a streaming
  scanner can show blocks arriving without a change here.
- Never: mascots, confetti, sounds on by default, jokes in the copy, gradients, 3D art, countdowns, badges.
- Details are part of the work: edges on whole pixels at rest, no clipped label, no layout jump when a number changes
  width (tabular digits), radii and gaps from the tokens, dark mode checked, a focus ring where the keyboard is.
- An empty state is earned and plain: "Nothing left that rebuilds by itself."
- Ideas not built yet: an optional quiet sound for the freeing moment, off by default, with its own setting.

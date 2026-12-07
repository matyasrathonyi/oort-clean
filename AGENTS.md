# oort clean: rules for agents

The product is "oort clean", lowercase. This repository is public and GPL-3.0. Start at `docs/SPEC.md`.

## This code deletes files. Rules that have no exception

- Never run a real clean, a real removal or a real put-back against a real user folder on any machine. Tests and
  manual checks work only inside a temporary folder the test made, passed in as the allowed root.
- The removal engine takes its allowed roots as a parameter. No code path defaults to the real home folder for
  removal. The command-line tool has no removing command.
- A check that must see the real app clean something runs in a throwaway VM guest, never on a host Mac.
- Reading and sizing real folders is fine. Never read a cloud-only file's contents and never cause a download.
- Never ask for Full Disk Access on a development Mac, never work around a permission refusal, never use `sudo`.

## Code

- Swift. One package: the core library (scanner, sizes, rules, plan, removal, holding) has no UI and no AppKit.
  The command-line tool and the app use it.
- Every source file starts with a short GPL-3.0 notice. Code taken from another GPL-3.0 project keeps that
  project's notice and is named in `NOTICE.md`.
- Every safety rule in `docs/SPEC.md` section 3 has at least one test that fails when the rule is broken.
- No dependency without a reason written in the pull request.
- Keep `.build/`, `build/`, `DerivedData/` and `dist/` out of Git. One DerivedData per checkout at `build/DD`.
- Run `xcodebuild` and `xcodegen` only through the lock: `lockf -k -t 900 /tmp/xcodebuild.lock ...`.

## Design

- Hard rule: every rounded corner is continuous (Apple's continuous curve). In SwiftUI use
  `RoundedRectangle(cornerRadius:style: .continuous)`. On a layer with a corner radius set
  `cornerCurve = .continuous`. A corner drawn by hand uses a continuous path. This holds while a shape animates.
- The only exceptions: a pill or a circle, and a corner derived around a pill so the two curves stay concentric.
  Name the exception in a comment when you use one.
- Nested corners stay concentric: inner radius = outer radius minus the inset.
- Hard rule of the oort suite, marks beside text: anything that sits in a row with text (an icon, a state coin, a
  tick box, a dot, a chevron, a spinner, a switch or other small control, an app icon) has its ink centre on the
  middle of the capitals of the text's first line, half the font's cap height above the baseline, within half a point
  measured on the render at 2x. Not on the line box, not on the x-height, not by eye, never with an offset, a padding
  or an alignment written at the call site: one shared component places it from the font's own metrics, for the view
  framework and for AppKit alike. The gap from a mark's ink to its text is one token per text size. When the text
  wraps, the mark stays with the first line; a picture that stands for a block of lines is centred on the block's ink,
  from the first line's capitals to the last line's baseline. Texts of two sizes on one line share a baseline. A line
  with a mark and the same line without it have the same height and baseline, so a mark appearing moves nothing.
  Labels in buttons, chips and rows have their capitals on the shape's middle.
- Here: `docs/DESIGN.md` section 11 says why and how; the component is `Sources/OortCleanUI/Design/MarkText.swift`
  (`MarkText`, `TextLine`, `.markBeside`, `MarkBlock`, `.capsCentred`) on the numbers of
  `Sources/OortCleanMenu/MarkBesideText.swift`. `Tests/OortCleanUITests/AlignmentRuleTests.swift` keeps hand-placed
  marks out of the source; `Tests/OortCleanDevTests/MarkTextTests.swift` measures the ink. A change that adds a row
  with a mark runs `oortclean-shots <folder> --align-only` and states the worst offset in its description.
- Interaction follows `docs/DESIGN.md` section 9, "Interaction rules": whole-row targets, hover, press and disabled
  states, keyboard, menus and VoiceOver. `Tests/OortCleanDevTests/InteractionTests.swift` checks them.

## Writing

- Plain short sentences. Lead with the result. No em dashes, no emoji.
- Never write a number, path or API name you did not read or measure.
- Never print or commit secret contents. Nothing private to the owner goes in this repository: no business plans,
  no personal paths, no notes from other repositories.

## Pull requests

- One pull request per builder. Say what was verified and what was not.
- Every pull request that adds a feature runs `scripts/budgets.sh` and states its numbers in the description
  (`docs/PERFORMANCE.md`, "Budgets"). A change to a limit in `scripts/budgets.tsv` says why.
- A change to a rule in `docs/SPEC.md` is named in the pull request title.

# oort clean's icons

oort clean draws its own interface with the oort icon set, the same marks as oort, so the two apps look like one
family. It uses no system symbols for its own interface. The only exceptions are pictures that stand in for other
apps' own icons (the sample icons of dummy Macs and renders).

## What is here

- `svg/<name>.svg`: every mark the app uses, on a 24 by 24 grid. Marks shared with oort keep oort's names and
  drawings unchanged. The marks drawn for oort clean are listed in `src/export.py` (`NEW`).
- `svg/menubar/menubar-clean.svg`: the menu bar glyph, on a 16 by 16 grid.
- `src/`: the generator that draws every mark (plain Python 3, standard library only).
  - `geo.py`: lines, circular arcs, boolean union and difference, round fillets, strokes, SVG output.
  - `build.py` and `glyphs.py`: oort's marks.
  - `clean.py`: the marks drawn for oort clean.
  - `menubar.py`: the menu bar glyph.
  - `export.py`: writes `svg/` and the Swift sources the app draws from.

## The rules of the set

- Grid 24 by 24, ink between 2 and 22. Round shapes may reach half a unit further. The menu bar grid is 16 by 16,
  ink between 1 and 15.
- One weight: every line cut out of a shape and every bar of a bare glyph (check, chevron, minus) is 2 wide, with
  round ends. Every bend is an arc.
- No sharp corners. Outer corners at least 1, inner corners at least 0.75. A tip that a cut leaves, and the tip of
  an arrow, is rounded at 1.5 or more, so nothing looks pointed at 16 px.
- Fills only. A mark is one or two layers of filled shapes. The front layer is whole and carries the mark on its own.
  A layer behind it, when the object truly has a part behind (the back panel of a folder, the glass of a magnifier),
  is the second tone (opacity 0.45) and is cut back so a gap of 1.5 shows between the two. Hide the second tone and
  the mark must still be named at 16 px.
- Most marks are one tone: solid shapes with their detail cut out (the slot of a box, the prompt of a terminal).
- State marks (done, attention, info, unknown) are one coin of radius 9 with the sign cut out.
- The menu bar glyph is one tone: oort's mark of three discs, the near one replaced by the product's sign at its full
  size. For oort clean that sign is a pie with a quarter cut out: the disk in use.
- Template only. The app colours a mark with the foreground style, as it colours text; the second tone is alpha.
- Each mark must read at 16 pt and at 24 pt, at 1x, in light and dark, and sit beside the others at the same
  optical size and weight. If a concept cannot be drawn clearly at 16 pt, it gets no mark.
- Original drawings only. Never trace or copy another icon set.

## Add or change a mark

1. Draw it in `src/clean.py` with the helpers there (`rrect`, `circle`, `bar`, `bent`, `polygon`, `soft`, `diff`,
   `union`, `holes`). A mark shared with oort is drawn in `build.py` or `glyphs.py`; change it there only together
   with oort.
2. Add its name and meaning to `NEW` (or `SHARED`) in `src/export.py`.
3. Run `python3 icons/src/export.py`. It rewrites `svg/`, `Sources/OortCleanUI/Design/OortIcon.swift` and
   `Sources/OortCleanMenu/MenuGlyph.swift`. Do not edit those two Swift files by hand.
4. Look at it: `oortclean-shots <folder> --icons-only` draws the contact sheet (every mark at 16 and 24 pt and its
   16 pt pixels at four times, light and dark) with the app's own drawing code.
5. `swift test --filter IconLibraryTests` checks that every mark has its SVG, draws inside its box and that no
   system symbol came back into the interface.

## How the app draws them

A mark is compiled into the binary as path data (moves, lines and circular arcs), read into a `CGPath` the first time
it is drawn and kept. `Icon(.folder, size: 13)` is the SwiftUI view; `size` is the size of the text beside it. The mark is
drawn 1.4 times that, square (oort draws an 18 pt mark beside 13 pt text). In the layout the view takes what a system
symbol took: its ink's width and `size` in height, so a mark against an edge keeps its ink on that edge.
`IconImages.image(_:size:)` gives AppKit a template image.
The menu bar part carries only the reader and its one glyph.

Measured on an M1 Max (2026-12-06): the path data of all 45 marks is about 20 KB in the binary, against 105,576 bytes
for an asset catalog of the same SVGs. The first mark drawn in a fresh process took about 5 ms either way (Core
Graphics starting up); the asset catalog added about 17 ms more for its first image, and the path data under 0.1 ms
per further mark.

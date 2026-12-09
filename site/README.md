# oort clean's website

One static page, a page for an address that holds nothing, and their styles, scripts, fonts and pictures. No build
step, no tracking, no analytics, no cookies, and nothing loaded from another host (`_headers` refuses it).

## Look at it

```sh
cd site && python3 -m http.server 4180 --bind 127.0.0.1
```

Open `http://127.0.0.1:4180/`. The page loads its scripts as modules, so `file://` does not work.

## The look

The page belongs to the family of the oort website: its tokens, grid, type, buttons, film grain, the questions and
the footer were taken over from it, with oort clean's own content. Four of its components came over as they are:
the rolling digits (`js/digits.js`), the footer's line that gives way under the hand (`js/foot.js`), the icons'
springs (`js/fx.js`) and the soft form of drawn objects (`css/shade.css`).

The ideas are oort clean's own. No section repeats an object of that website, and none is a picture of the app's
window. Each section draws one idea and lets the visitor handle it:

- The hero: the free space as one large figure beside a heap of what can go, one piece for each thing, as large as
  its size. Pieces fall and stack under gravity; a clean takes the orange ones, their figures fly to the free space,
  what rested on them falls, and the figure grows into the room they left.
- "Apps at their true size": a waterline. The app floats above it, what it keeps elsewhere hangs below, and the
  figure goes from what Finder shows to the true size.
- "System Data, explained": one grey block that breaks into three named groups.
- "What is yours stays yours": one set of files, three ways to look at it.
- "Where it all went": the Map, loose on the page, the one true picture of the app. A scan builds it; a press opens
  a part; every block has a face.
- "Free. No account.": what the app never does and what leaves the Mac, with one drawn promise: a clean never signs
  you out.

Orange means the same thing everywhere: one press frees this.

The page speaks to any Mac owner. The cleanups for people who build software are one quiet sentence at the end of
"Free. No account.".

Every figure on the page comes from one made-up Mac, `js/sample.js`: an ordinary person's Mac with a 500 GB disk,
nearly full. It is a sample and the page says so. Its sums are checked when the file loads. The names and sentences
of the System Data parts are the app's own (`Sources/OortCleanCore/SystemData/SystemDataCatalog.swift`).

| File | Holds |
|---|---|
| `css/base.css`, `kit.css`, `grain.css`, `fx.css`, `shade.css` | tokens, grid, type, the shared buttons, the grain, the mark's reaction, the form of drawn objects |
| `js/sample.js` | the sample Mac: every figure of the page |
| `js/motion.js` | the spring, the fixed-step loop and the small helpers every piece uses |
| `css/digits.css`, `js/digits.js`, `assets/dg-grain-*.png` | the one number transition of the page |
| `css/hero.css` | the first screen: masthead, title, button |
| `css/pile.css`, `js/pile.js` | the hero's piece: the heap and the figure |
| `css/apps.css`, `js/apps.js` | "Apps at their true size": the waterline |
| `css/system.css`, `js/system.js` | "System Data, explained": the block and its groups |
| `css/files.css`, `js/files.js` | "What is yours stays yours": the files and their three arrangements |
| `css/map.css`, `js/map.js` | "Where it all went": the Map, the scan, the faces, opening a part |
| `css/trust.css`, `js/trust.js` | "Free. No account.": the promises, the browser piece, what leaves the Mac |
| `css/sections.css` | the footer's line without scripts, the 404 page |
| `css/faq.css`, `js/faq.js`, `js/faq-early.js`, `js/faq-reserve.js` | the questions' accordion |
| `css/foot.css`, `js/foot.js` | the footer and its line |
| `js/release.js` | the download: one constant |
| `js/site.js` | turns the Download buttons on when there is a release |
| `fonts/` | Funnel Display and Funnel Sans, unmodified, under the SIL Open Font License 1.1 (the two `OFL-*.txt`) |

Rules the page keeps: no inline script or style and no `data:` address (`_headers` refuses them), so a script sets
styles on elements only; every piece says everything in plain text without scripts and stands still under reduced
motion; frames run only while something moves; nothing plays off screen or under the keyboard's focus.

What the page may say is what `docs/SPEC.md` says the app does. The sections lean on these parts of it: "Junk" and
"Junk, first groups" (what a clean takes, what is only listed), "System Data by cause" (it names causes and sizes
and removes nothing new), "Apps" (true size, an app goes with what belongs to it, leftovers are never ticked), and
"Your own files: Largest, Old and Duplicates".

## The download

`js/release.js` holds one constant, `RELEASE`: the version, the build, the address of the DMG and its SHA-256. While
its `url` is null the page says that oort clean is not released yet and both buttons read "Coming soon". A release
sets the four values and changes nothing else: the line at the top goes, both buttons lead to the DMG, and the fine
print shows the version and the checksum. A release with a missing or malformed value counts as no release.

The update feed's place is `site/appcast.xml`, served as `/appcast.xml`. The file is not here yet; `_headers` already
keeps it from being served stale.

## Publish

The preview is a Cloudflare Pages project. From the repository's root:

```sh
wrangler pages deploy site --project-name oortclean --branch main
```

## Before a release

- The system requirement in the footer and in the last question comes from `project.yml` (`LSMinimumSystemVersion`)
  and `docs/RELEASE.md` (the Release build is arm64 only). Change them together.
- The privacy sentence is the one of `docs/SPEC.md` section 7, "Updates" (it comes to main with the updater): "oort clean asks oortclean.com once a day
  whether a new version is out. Nothing about your Mac or your files is sent. You can turn this off in Settings."
  It stands in "Free. No account." and in the question "What leaves my Mac?". It is true of an app that has the
  updater. Change the page with the sentence.

# oort clean's website

One static page, a page for an address that holds nothing, and their styles, scripts, fonts and pictures. No build
step, no tracking, no analytics, no cookies, and nothing loaded from another host (`_headers` refuses it).

## Look at it

```sh
cd site && python3 -m http.server 4180 --bind 127.0.0.1
```

Open `http://127.0.0.1:4180/`. The page loads its scripts as modules, so `file://` does not work.

## The look

The page has the look of the oort website: its tokens, grid, type, buttons, film grain, the hero's composition, the
questions and the footer were taken over from it, with oort clean's own content. Three of its components came over
as they are: the rolling digits (`js/digits.js`), the footer's line that gives way under the hand (`js/foot.js`) and
the icons' springs (`js/fx.js`). The hero's box runs that site's engine (`js/hero.js`) on this app's sample Mac.

What is oort clean's own:

- The sections between the hero and the questions show the app itself, redrawn live in the browser from the app's
  tokens and measured on the app's renders (`css/app.css`): the Overview's window with a scan that builds the Map,
  Junk's pile with the app's clean scene, the tools' own commands, and the Apps grid. They move as the app moves
  (`docs/DESIGN.md`, sections 4 and 5): the same spring, the same order of arrival, the same scene of a clean.
- The window follows the visitor's light or dark setting, as the app does. The page itself is dark in both, like
  the oort website, and so are the pieces that lie loose on it.
- "What it never does" strikes each word through in the page's one orange, which marks what is taken away.

Every figure on the page is the app's own sample Mac ("A 256 GB Mac, nearly full",
`Sources/OortCleanDev/Dummy/DummyScenarios.swift`). Every sentence about a rule is the rule's own
(`Sources/OortCleanCore/Resources/rules.json`). A change to either changes the page in the same pull request.

| File | Holds |
|---|---|
| `css/base.css`, `kit.css`, `grain.css`, `fx.css` | tokens, grid, type, the shared buttons, the grain, the mark's reaction |
| `css/hero.css`, `js/hero.js` | the first screen: masthead, title, button, the sample disk and its loop |
| `css/digits.css`, `js/digits.js`, `assets/dg-grain-*.png` | the one number transition of the page |
| `css/app.css` | the app redrawn: window, sidebar, header, buttons, blocks, detail line, in the app's points |
| `css/map.css`, `js/map.js` | "Where it all went": the Overview's window, the scan, the pointer, a clean |
| `css/junk.css`, `js/junk.js` | "Junk that rebuilds itself": the pile, the clean scene, the free figure |
| `css/tools.css`, `js/tools.js` | "Tools do their own cleanup": the rules that run a tool's own command |
| `css/apps.css`, `js/apps.js` | "Apps at their true size": the grid, the parts of an app's true size |
| `css/sections.css`, `js/never.js` | "What it never does", "Free and open source", the 404 page |
| `css/faq.css`, `js/faq.js`, `js/faq-early.js`, `js/faq-reserve.js` | the questions' accordion |
| `css/foot.css`, `js/foot.js` | the footer and its line |
| `js/release.js` | the download: one constant |
| `js/site.js` | turns the Download buttons on when there is a release |
| `fonts/` | Funnel Display and Funnel Sans, unmodified, under the SIL Open Font License 1.1 (the two `OFL-*.txt`) |
| `assets/shots/` | the app's renders, shown where scripts do not run |

Rules the page keeps: no inline script or style and no `data:` address (`_headers` refuses them), so a script sets
styles on elements only; every piece shows a meaningful still without scripts and under reduced motion; frames run
only while something moves; nothing plays off screen.

## The download

`js/release.js` holds one constant, `RELEASE`: the version, the build, the address of the DMG and its SHA-256. While
its `url` is null the page says that oort clean is not released yet and both buttons read "Coming soon". A release
sets the four values and changes nothing else: the line at the top goes, both buttons lead to the DMG, and the fine
print shows the version and the checksum. A release with a missing or malformed value counts as no release.

The update feed's place is `site/appcast.xml`, served as `/appcast.xml`. The file is not here yet; `_headers` already
keeps it from being served stale.

## The pictures

The renders in `assets/shots/` are drawn by `oortclean-shots` (`docs/DEV.md`) from a made-up Mac, at 2x, light and
dark, and read nothing from a real disk:

```sh
swift run oortclean-shots <folder> --window-pass --scale 2 --only "<state>"
```

The states are named in `Sources/OortCleanDev/StageStates.swift`. The page uses the 960 by 640 renders of `overview`,
`junk pile` and `apps` (`<state>-default-light.png` and `-dark.png`), converted with `cwebp -lossless -z 9`. They are
what a browser without scripts shows, and they are what the live pieces are measured on: the places of the Map's
blocks in `js/map.js` and of the pile's tiles in `js/junk.js` are pixels of these renders. When the app's look
changes, render again, measure again, and compare the live piece with the render side by side.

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
  It stands in "Free and open source" and in the question "What leaves my Mac?". It is true of an app that has the
  updater. Change the page with the sentence.

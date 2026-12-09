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
questions and the footer were taken over from it, with oort clean's own content. What differs:

- The hero's box draws a sample Mac's disk in the app's own Map colours (`docs/DESIGN.md` section 2). Pressing
  "Can go" cleans it; untouched, it cleans once by itself.
- The pictures are real renders of the app, in frames that follow the visitor's light or dark setting, as the app
  does. The page itself is dark in both, like the oort website.
- "What it never does" strikes each word through in the page's one orange, which marks what is taken away.

| File | Holds |
|---|---|
| `css/base.css`, `kit.css`, `grain.css`, `fx.css` | tokens, grid, type, the shared buttons, the grain, the mark's reaction |
| `css/hero.css` | the first screen: masthead, title, button, the sample disk |
| `css/sections.css` | the picture sections, "What it never does", "Free and open source", the 404 page |
| `css/faq.css`, `css/foot.css` | the questions and the footer |
| `js/release.js` | the download: one constant |
| `js/site.js` | turns the Download buttons on when there is a release; the hero's sample disk |
| `js/fx.js`, `js/faq.js`, `js/faq-early.js`, `js/faq-reserve.js` | the icons' springs and the questions' accordion |
| `fonts/` | Funnel Display and Funnel Sans, unmodified, under the SIL Open Font License 1.1 (the two `OFL-*.txt`) |
| `assets/shots/` | the app's pictures |

## The download

`js/release.js` holds one constant, `RELEASE`: the version, the build, the address of the DMG and its SHA-256. While
its `url` is null the page says that oort clean is not released yet and both buttons read "Coming soon". A release
sets the four values and changes nothing else: the line at the top goes, both buttons lead to the DMG, and the fine
print shows the version and the checksum. A release with a missing or malformed value counts as no release.

The update feed's place is `site/appcast.xml`, served as `/appcast.xml`. The file is not here yet; `_headers` already
keeps it from being served stale.

## The pictures

Every picture is drawn by `oortclean-shots` (`docs/DEV.md`) from a made-up Mac, at 2x, light and dark, and reads
nothing from a real disk:

```sh
swift run oortclean-shots <folder> --window-pass --scale 2 --only "<state>"
```

The states are named in `Sources/OortCleanDev/StageStates.swift`. The page uses the 960 by 640 renders
(`<state>-default-light.png` and `-dark.png`), converted with `cwebp -lossless -z 9`. The renderer draws off screen, where
macOS adds no window buttons, so `css/sections.css` draws the three lights where the app puts them.

## Publish

The preview is a Cloudflare Pages project. From the repository's root:

```sh
wrangler pages deploy site --project-name oortclean --branch main
```

## Before a release

- The system requirement in the footer and in the last question comes from `project.yml` (`LSMinimumSystemVersion`)
  and `docs/RELEASE.md` (the Release build is arm64 only). Change them together.
- "Nothing leaves your Mac" is true of the code while the app opens no network connection
  (`scripts/budgets.tsv`, `forbid-source`). An app that checks for updates changes that sentence, the fact beside it
  and the question "What leaves my Mac?".

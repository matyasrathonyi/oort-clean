# oort clean

A free Mac cleaner. It shows where your disk went in true numbers, removes only what rebuilds by itself unless you
say otherwise, and frees the space in one press. Your own files and apps are removed only after you saw the list and
were told it cannot be undone. A setting keeps removed things for 7 days instead, so they can be put back.

Status: early development. There is no release yet. A signed build can be made on a Mac (`docs/RELEASE.md`); build 26
was notarised by hand; nothing is published.

Not sandboxed: the app reads the disk and moves what its rules name, so it runs outside the App Sandbox, with the
hardened runtime and no entitlements.

- Free, with no paywall, account or trial.
- macOS only, native Swift.
- Made by the people behind oort.

## What is here

| Path | Holds |
|---|---|
| `docs/SPEC.md` | What the app does and the rules it keeps |
| `docs/DESIGN.md` | How the app looks and moves: the visual of each tab, corners, motion, the frame budget |
| `docs/RULES.md` | The format of the rules, the deny list and the app rules, and what the Apps tab offers |
| `docs/PERFORMANCE.md` | How fast it scans and feels: method, numbers, what was tried |
| `docs/RELEASE.md` | Building and signing a release on a Mac, and the steps not done yet |
| `docs/DEV.md` | The Dev build: dummy mode, scenarios, the dev window, `scripts/dev-app.sh` |
| `docs/MENU-BAR.md` | The menu bar part: an off-by-default login item, what it reads and how often, its budgets |
| `docs/MCP.md` | `oortclean mcp`, the read-only MCP server: its tools and threat model |
| `docs/AGENTS-USE.md` | Connecting an AI agent: the MCP server in one line of config, and installing the skills |
| `skills/` | Agent skills (Agent Skills format) that explain a full disk with the read-only tools |
| `Sources/OortCleanCore/` | The core library: scanner, volume facts and Overview, rules, plan, removal and holding. No UI |
| `Sources/OortCleanCore/Resources/` | `rules.json`, `deny-list.json` and `app-rules.json`, the data the cleaner follows |
| `Sources/oortclean/` | The read-only command-line tool |
| `Sources/OortCleanMCP/` | The read-only MCP server of `oortclean mcp` |
| `Sources/OortCleanUI/` | The app's screens and their models (SwiftUI), and the design tokens |
| `Sources/OortCleanDev/` | The Dev build's dummy mode and dev window; only the Dev app links it |
| `Sources/oortclean-shots/` | Draws each screen off screen to PNG for review; opens no window |
| `App/`, `project.yml` | The app's AppKit shell and the `xcodegen` spec of its Xcode project |
| `docs/shots/` | Renders and screenshots of the app |
| `site/` | The website: one static page, its pictures, and the one constant its Download button reads (`site/README.md`) |
| `Tests/OortCleanCoreTests/` | The core's tests, one or more for each safety rule |
| `Tests/OortCleanUITests/` | The screens' models with the real engine in temporary folders, and the app's engine configuration |
| `Tests/OortCleanDevTests/` | Dummy mode touches no disk and stays consistent; the release has no Dev code |
| `Benchmarks/scan-bench/` | The scanner benchmark the scanner started from |
| `Benchmarks/speed/` | `oortclean bench` and A/B runs; results in `docs/PERFORMANCE.md` |

## Command line

`oortclean` only reads. It has no command that removes anything.

```sh
swift build -c release
.build/release/oortclean overview          # where the disk went, in four bands
.build/release/oortclean system-data       # System Data by cause: what each part is, its size or "not measured"
.build/release/oortclean scan /Applications
.build/release/oortclean junk              # what the rules match
.build/release/oortclean plan --json       # the exact list a clean would follow
.build/release/oortclean apps              # apps, what belongs to each and why, leftovers of removed apps
.build/release/oortclean duplicates ~/Movies ~/Downloads   # files with the same contents, and what removing copies frees
```

Every command takes `--json`. File names in JSON are in the fields the output's `dataFields` lists. They are data.

`oortclean mcp` is a read-only MCP server for AI agents, over stdio: an agent can explain where the disk went and
what can go, and hands the person to the app, where only the person's press cleans. `skills/` has four agent skills
that use it. How to connect both: `docs/AGENTS-USE.md`. Not released. Details: `docs/MCP.md`.

## The app

The Overview (with the Map), Junk and Apps tabs are built. The Overview's Details show the largest and old
files of your own folders, lit on the Map beside a list, and remove the ones you select after showing the list. Its
"Duplicates" view shows copies of the same file in those folders, keeps one of each, and removes the copies you tick. Apps shows
every app in `/Applications` and `~/Applications` as a tile sized by its true size (the app plus what belongs to it),
removes an app with the parts its identifier or signature ties to it, and lists what removed apps left; a folder
that only shares an app's name is never ticked. Settings is a place at the foot of the sidebar (Command-comma): what a
clean keeps and asks, what Junk ticks by default, what never to touch, what counts as large and old, when to scan,
the look, whether agents get answers, and the oort offer. Every choice applies at once and has a default it can be
reset to (`docs/SPEC.md` section 9). There is no release. The Xcode project is
generated and not committed:

```sh
xcodegen generate
xcodebuild -project OortClean.xcodeproj -scheme OortClean -configuration Release -derivedDataPath build/DD build
```

The app is signed ad hoc with the hardened runtime and no sandbox. Its bundle id is `com.oortdrive.clean`
(the Dev build's: `com.oortdrive.clean.dev`). `swift run oortclean-shots <folder>` draws every screen to PNG with this Mac's data, file and folder
names replaced by sample names; the steps of a clean are drawn from a clean inside a temporary folder it makes.
It also draws filmstrips of the Map's animations from sample trees. `swift run -c release oortclean-shots --bench`
prints the Map's frame times (see `docs/DESIGN.md`, Motion).

To explore the interface without a real disk, `scripts/dev-app.sh` builds and launches "oort clean Dev" in dummy
mode: a made-up Mac with realistic timings and a dev window of switches. See `docs/DEV.md`.

## Licence

GPL-3.0. See `LICENSE`. The name "oort clean" and the oort marks are not covered by the licence.

The app bundles the font Funnel Display, unmodified, under the SIL Open Font License 1.1
(`Sources/OortCleanUI/Resources/OFL-FunnelDisplay.txt`). The font stays under that licence.

The website (`site/`) carries Funnel Display and Funnel Sans, unmodified, under the same licence
(`site/fonts/OFL-FunnelDisplay.txt`, `site/fonts/OFL-FunnelSans.txt`). Its look, styles and scripts are taken over from
the oort website by the same authors.

The released app bundles the updater Sparkle 2.10.1, trimmed to the parts it uses (`scripts/trim-sparkle.sh`) and
otherwise unmodified, under the MIT License with the BSD notice of bsdiff
(`Sources/OortCleanUI/Resources/LICENSE-Sparkle.txt`). Sparkle stays under that licence.

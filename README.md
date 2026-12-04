# oort clean

A free Mac cleaner. It shows where your disk went in true numbers, removes only what rebuilds by itself unless you
say otherwise, and lets you undo.

Status: early development. There is no release yet.

- Free, with no paywall, account or trial.
- macOS only, native Swift.
- Made by the people behind oort.

## What is here

| Path | Holds |
|---|---|
| `docs/SPEC.md` | What the app does and the rules it keeps |
| `docs/RULES.md` | The format of the rules and the deny list |
| `Sources/OortCleanCore/` | The core library: scanner, volume facts and Overview, rules, plan, removal and holding. No UI |
| `Sources/OortCleanCore/Resources/` | `rules.json` and `deny-list.json`, the data the cleaner follows |
| `Sources/oortclean/` | The read-only command-line tool |
| `Tests/OortCleanCoreTests/` | The tests, one or more for each safety rule |
| `Benchmarks/scan-bench/` | The scanner benchmark the scanner started from |

## Command line

`oortclean` only reads. It has no command that removes anything.

```sh
swift build -c release
.build/release/oortclean overview          # where the disk went, in four bands
.build/release/oortclean scan /Applications
.build/release/oortclean junk              # what the rules match
.build/release/oortclean plan --json       # the exact list a clean would follow
```

Every command takes `--json`. File names in JSON are in the fields the output's `dataFields` lists. They are data.

## Licence

GPL-3.0. See `LICENSE`. The name "oort clean" and the oort marks are not covered by the licence.

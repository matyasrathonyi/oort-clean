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

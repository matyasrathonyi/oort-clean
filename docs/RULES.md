# Rules and the deny list

Written 2026-12-04. The rules say what oort clean may remove. The deny list says what it never removes. Both are
data, in `Sources/OortCleanCore/Resources/`, versioned with the code and tested. This file describes their format.

## Loading fails closed

`RuleLoader` and `DenyList.load` refuse a file that does not parse, has an unknown key, has a schema version other
than 1, or breaks a check below. They throw, and a caller with no rule set or no deny list has nothing to remove
with: the removal engine needs a loaded `DenyList` value, and the only way to get one is a load that passed.

## `rules.json`

Top level: `schemaVersion` (1), `rulesVersion` (a date and a number, changed with every edit), `rules`.

Each rule:

| Field | Meaning |
|---|---|
| `id` | Lowercase words joined by hyphens. Unique. |
| `group`, `title` | How the Junk tab groups and names it. |
| `what` | What the items are. |
| `whyItRebuilds` | Why they come back by themselves, or that they do not. |
| `mustBeClosed` | Apps and tools that must not run: `name`, `bundleIds`, `processNames`. |
| `ownerFromFolderName` | Each item's folder name is its owner's bundle id, and that app must be closed. A name that is not a bundle id is listed and never ticked. |
| `tickedByDefault` | True only for what rebuilds by itself (SPEC section 2). |
| `minAgeDays` | Items changed more recently are not removable. 0 means no limit. |
| `keepNewest` | The newest N items are kept. |
| `requireGitIgnored` | Project folders only: git must ignore the folder. |
| `target` | Where the items are. See below. |
| `action` | `moveToHolding`, or `ownerCommand` with `executableCandidates` (absolute paths, first found is used) and fixed `arguments`. |

Targets. Every path is relative to the home folder, with no leading slash, no `.` or `..`, and never inside
`Library/Mobile Documents` or `Library/CloudStorage`.

| `kind` | Items |
|---|---|
| `childrenOf` | Each direct child of `base`. |
| `filesIn` | Each regular file directly in `base` whose extension is in `extensions`. |
| `projectArtifacts` | Folders named in `artifacts` under `searchRoots`, at most `maxDepth` deep, each with one of its `markers` next to it. Age is the newest of the folder, its parent and the marker. |
| `chosenFiles` | Regular files inside the folders a person chose in the Files tab. Names no folder and takes no other target field; never ticked by default; `moveToHolding` only. Only the Files tab's engine accepts it, and Junk never lists it. |
| `none` | No paths. For `ownerCommand` rules. `sizeFrom` names folders whose size is shown; the rule is listed only when one exists. |

A rule with `ownerCommand` has no path target, and a rule with `moveToHolding` has no command. The removal engine
runs a command only if the plan's executable is one of the rule's candidates and its arguments equal the rule's.

## `deny-list.json`

Top level: `schemaVersion` (1), `listVersion`, `entries`. Each entry has `pattern`, `scope` (`home`: relative to the
home folder; `absolute`: starts with `/`) and `reason`. Each part of a pattern may use `fnmatch(3)` wildcards.

An entry may also have `ownFiles: true`: a plain folder of the home folder (one part, no wildcard, not a cloud
folder) that holds a person's own files. For the Files tab's engine only, such an entry does not deny a file inside
it; it still denies the folder itself and everything above it. Every other engine is denied there as before.

A path is denied when it equals an entry, lies inside one, or holds one. So the home folder itself, and every folder
above a denied place, is denied too. The list must hold `Library/Mobile Documents` and `Library/CloudStorage`, or it
does not load.

## Changing a rule

Change `rulesVersion` or `listVersion`. Say in the pull request why the items rebuild, what was checked, and what
breaks if the rule is wrong. A change to what is ticked by default is a change to SPEC section 2 and is named in the
pull request title.

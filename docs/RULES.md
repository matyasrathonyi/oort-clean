# Rules and the deny list

Written 2026-12-04. The rules say what oort clean may remove. The deny list says what it never removes. The app rules
say what belongs to an app, and how that is proved. All three are data, in `Sources/OortCleanCore/Resources/`,
versioned with the code and tested. This file describes their format.

## Loading fails closed

`RuleLoader`, `AppRuleLoader` and `DenyList.load` refuse a file that does not parse, has an unknown key, has a schema version other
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

An entry may also have `apps: true`. Only `/Applications`, `Library/Containers` and `Library/Group Containers` may
carry it; any other entry with it does not load. For the Apps tab's engine only, such an entry does not deny an item
inside it; it still denies the folder itself and everything above it. Every other engine is denied there as before.

A path is denied when it equals an entry, lies inside one, or holds one. So the home folder itself, and every folder
above a denied place, is denied too. The list must hold `Library/Mobile Documents` and `Library/CloudStorage`, or it
does not load.

## `app-rules.json`

The Apps tab's rules. What belongs to an app is decided by evidence, never by a name alone.

Top level: `schemaVersion` (1), `rulesVersion`, `appFolders`, `neverOfferedPrefixes`, `neverLeftoverSuffixes`,
`places`.

| Field | Meaning |
|---|---|
| `appFolders` | Where removable apps are. Only `/Applications` (`absolute`) and `Applications` in the home folder (`home`) load. Apps directly in them, or one level down inside a plain folder, are listed. |
| `neverOfferedPrefixes` | Identifiers never offered, as an app or as a leftover. Must hold `com.apple.`; it also holds `group.com.apple.` and oort clean's own. Any identifier containing `com.apple.` is never offered either. |
| `neverLeftoverSuffixes` | Identifiers never listed as leftovers: apps another store manages (`-setapp`, `.setapp`). |
| `places` | Where an app's parts may be, each with the evidence that proves a part is the app's. |

Each place:

| Field | Meaning |
|---|---|
| `id` | Starts with `app-`. Junk's rule ids never do, so a held clean's tab is known by its ids. |
| `title`, `because` | What the person reads: the part's name and, in a few words, why it belongs. |
| `base` | Relative to the home folder, always inside `Library`, never a dot-folder, a cloud folder, `Library/Keychains`, `Library/Mail`, `Library/Messages` or the phone backups. Only the app bundle's place has none. |
| `evidence` | See below. |
| `suffixes` | `identifierName` only: the part's name is the identifier followed by exactly one of these. |
| `needsFullDiskAccess` | macOS 27 lets an app open other apps' containers only with Full Disk Access. Without it the place is not opened and the tab says so. Container places must say true. |
| `tickable` | A part found here may be ticked when it belongs to this app alone. |
| `forLeftovers` | Looked at when finding what removed apps left. |

Evidence, strongest first:

| `evidence` | Proof |
|---|---|
| `appBundle` | The app itself, in an app folder. Its `Info.plist` names its identifier; the engine reads it again before the move. |
| `containerMetadata` | A container whose own record (`.com.apple.containermanagerd.metadata.plist`, key `MCMMetadataIdentifier`) names the app or a bundle inside it. The folder's name does not count. |
| `groupEntitlement` | A group container named by an application group in the code signature of the app or a bundle inside it. If another installed app declares the same group, it is never ticked and says who else uses it. |
| `identifierName` | A file or folder named exactly with the app's identifier (or a bundle inside it), plus one of the place's suffixes. |
| `identifierByHost` | `<identifier>.<this Mac's id>.plist` in `Preferences/ByHost`. |
| `launchAgentNamesApp` | A launch agent plist whose `Label` or `AssociatedBundleIdentifiers` names the app, or whose program lies inside the app. |
| `nameHint` | A folder whose name is the app's name. Only a hint: shown as "may belong to this app, look before you remove it", never ticked, never a leftover, and the engine refuses it. The file does not load if such a place is tickable. |

Whatever a rule says, the Apps tab never offers anything in Documents, Desktop, Downloads, Movies, Music, Pictures,
Public, a cloud folder or a dot-folder of the home folder (`AppsReader.outsideOfferedPlaces`), and its engine refuses
them again at removal.

### What is offered, in plain words

- An app is offered when it is in an app folder, not Apple's, not oort clean itself, not running, has no system
  extension, and this user may move it. Otherwise it is shown with the reason and nothing is ticked.
- What belongs to it is ticked when the evidence above ties it to this app alone.
- A part shared with another installed app is shown, unticked, with that app's name.
- A folder that only has the app's name is shown, unticked, with "Show in Finder".

### Leftovers of removed apps

Support files are listed as a removed app's only when all of these hold, so a helper, a command-line tool, an app of
another store or an app installed elsewhere is not listed:

1. The name is a bundle identifier of three parts or more, not Apple's, not another store's.
2. No installed app, no bundle inside one, and no running process has that identifier.
3. No installed or running app shares its first two parts (`com.vendor`), and none is a prefix or an extension of it.
4. Launch Services knows no copy of it outside a Trash.
5. It was an app with windows: macOS saved its windows, made it a container, or its settings hold window positions.

Leftovers are never ticked by default. Their parts are found in the places marked `forLeftovers`, by the same exact
names and container records.

## A person's own lists

SPEC section 3, rule 11. Not data in this repository: each person's own, in the app's preferences (the domain
`com.oortdrive.clean`, key `OortCleanPersonalLists`, written only by the app's Settings). The value is JSON:
`schemaVersion` (1), `keep`, `skip` and `released`, each a list of absolute paths. `PersonalLists.decode` refuses a
value that does not parse, has an unknown key, another schema version, or an entry that is not a plain absolute
path or is `/`; then nothing is removed.

| List | What it means |
|---|---|
| `keep` | A file or folder. Never offered, never ticked, never removed, nor anything inside it, nor a folder that holds it. |
| `skip` | A folder no scan enters. Shown as not looked at. Kept too. |
| `released` | Entries the person took off `keep` or `skip`. What lies under one is offered unticked until the person ticks it. Adding the entry again drops it from here. |

Where it is enforced: `Matcher` (Junk: a kept item is not listed and is named in the group's `keptByYou`; a skipped
place is not read and is named in `notLookedAt`), `AppsReader` (a kept part is shown, not removable, not ticked),
`CleanPlan.keeping` (every tab's plan, and `oortclean plan`), `RemovalEngine` (every scope, read again at the start
of each run), and the scans (`ScanOptions.avoid`, `FilesScanOptions.avoid`, the Apps sizes). An entry is compared as
written and as resolved, so a symlink does not hide it.

## Changing a rule

Change `rulesVersion` or `listVersion` (the app rules have their own `rulesVersion`). Say in the pull request why the items rebuild, what was checked, and what
breaks if the rule is wrong. A change to what is ticked by default is a change to SPEC section 2 and is named in the
pull request title.

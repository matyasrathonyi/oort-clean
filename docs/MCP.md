# oort clean for agents: `oortclean mcp`

Written 2026-12-05. Not released: there is no build of oort clean to download yet, and the server is not listed in
any MCP directory.

`oortclean mcp` is a read-only MCP server for an AI agent. It runs as a subcommand of the read-only command-line
tool and speaks over standard input and output, so nothing listens on a port. An agent can read what oort clean sees
and explain it. Only a person, in oort clean's own window, can run a clean (SPEC section 5). Agents got this
read-only server and skills instead of proposals on 2026-12-05 (the owner's decision, SPEC section 5).

## Add it to an agent

Build the tool (`swift build -c release`), then point the agent at it. One line of config for most agents;
`docs/AGENTS-USE.md` has the line for Claude Code, Codex and others, and how to install the skills in `skills/`.

```json
{ "mcpServers": { "oort-clean": { "command": "/path/to/oortclean", "args": ["mcp"] } } }
```

Options: `--dev` reads the Dev build's folder (`oort clean Dev`) instead of the released app's, and links to
`oortclean-dev://`; `--home PATH` uses another home folder, for tests; `--threads N`.

## Protocol

JSON-RPC 2.0, one message per line on stdin and stdout; logs go to stderr only. The server is dual-era (the
specification's word):

- MCP revision 2026-07-28, the current one when this was written (read at modelcontextprotocol.io on 2026-12-04):
  stateless, `server/discover`, `tools/list`, `tools/call`, with `io.modelcontextprotocol/protocolVersion` and
  `io.modelcontextprotocol/clientCapabilities` in each request's `_meta`. Results carry `resultType: "complete"`
  and `io.modelcontextprotocol/serverInfo`. An unknown version gets error -32022 with the supported list.
- For clients that open with `initialize`: revisions 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05, with
  `initialize`, `notifications/initialized`, `ping`, `tools/list` and `tools/call`. An unknown version in
  `initialize` is answered with 2025-11-25.

Implemented directly in Swift with Foundation (`Sources/OortCleanMCP/`); no third-party dependency.

## Tools

Every tool is marked `readOnlyHint: true`, `destructiveHint: false`. None takes a path.

| Tool | What it returns |
|---|---|
| `why_is_disk_full` | One call for "why is my disk full": capacity, free and used space, the largest causes largest first (your files, apps, each measured part of System Data, other app and system files, and the space the scan could not name: "Only macOS can read", or "Needs Full Disk Access" with the action to open its settings when that access is off; its `kind` stays `unexplained`), what Junk could free at the app's last read (`junkCanGo`) and what Clean frees by default (`junkTickedByDefault`), with what each frees only once macOS removes its local snapshots (`junkCanGoLater`, `junkTickedByDefaultLater`), the largest Junk groups with what comes after, the places not looked at by the access that would show them, and the hand-off sentence. Reads only what the app saved at its last scan, with when (`scannedAt`, `junkScannedAt`); it scans nothing (since 2026-12-07; before, it ran Junk's rules fresh). With no saved Junk read the Junk figures are null. |
| `overview` | The disk's size, free space and the four bands, as the app saved them at its last scan. Reads no folder. |
| `system_data` | System Data by cause, as the app saved it with its last Overview: each cause with its true size or "not measured", what it is, whether macOS frees it by itself, the one safe action and the access that was missing (`docs/SYSTEM-DATA.md`). Reads no folder and never scans. |
| `junk` | Scans for junk now: what the rules match. Its description says a call is a scan of the home folder, so an agent calls it only when the person wants Junk read now. Each group: what it is, why it comes back, `afterwards` (what the person waits for after a clean, when the rule names it), the apps that must be closed, what is kept by the person's lists, and places it could not read. Each item: what removing it frees at once, `freesLater` (what it frees once macOS removes Time Machine's local snapshots that hold it), `heldBySnapshotOfAnotherApp` (what a snapshot another app made holds: it comes back only when that snapshot is removed, and such an item is not ticked by default), `canGo`, `tickedByDefault`, and the reasons it cannot go now. Totals: `canGoBytes`, `tickedByDefaultBytes` (an item whose size cannot be read counts by its allocated size, as in the app), and their `...LaterBytes`. |
| `apps` | Reads the installed apps now (its description says so): their true size and parts, why each part belongs, and removed apps' leftovers. |
| `background_items` | What starts at login or runs in the background: how each runs, whether its program is still there, who signed it, the app it belongs to and why, what removed apps left (first), and why oort clean leaves an item alone. Read from files only, with no prompt; changes nothing. |
| `large_files` | The largest files of the person's own folders, from the app's saved read. |
| `duplicates` | Groups of copies in those folders: the copy that stays, and what removing each other copy frees. |
| `recently_removed` | Listed only while a clean still holds something, or has an item whose delete did not finish (or has a receipt it cannot read): what is held, and until when. Answers either way. Every clean with a receipt is reported, at most 200: `totals` (items held and their bytes, put back, freed one by one, not deleted), and each item with `putBack`, `freed` and `notDeleted` (its delete began and did not finish, or may have begun under its held name in a log of an earlier build: it is not held, is never put back, and a later free tries again, at every launch too; its `allocated` is the size the receipt recorded). A receipt or log larger than 8 MB is read a line at a time for its totals and its items are not listed (`itemsListed` false); one that cannot be read is reported with `readable` false. |
| `journal` | The last runs of the journal of cleans (SPEC section 10), newest first: cleans, frees, put-backs and Tune up tasks, each with when, what started it, how many items were freed, held, put back, skipped or failed and their bytes, the same per rule, each command with its exit status, the free space before and after, and up to 20 skipped or failed items with their reasons. `finished` false: the run stopped midway. `limit` (1 to 50, default 5) and `items` (true lists each run's items, at most 500). For "did my last clean go well". Reads only the journal's files, at most 32 MB each. |
| `keep_list` | The person's keep list and skip list, as set in Settings. |
| `hand_to_person` | What to tell the person who asks to clean: the words, `oortclean://junk` (or another tab), the command `open oortclean://junk`, and `open -a "oort clean"` as the fallback. The server runs none of it. |

`large_files` and `duplicates` read only the folders the app read for the person's own files. The app writes them to
`~/Library/Application Support/oort clean/Agents/read-folders.json` when Largest, Old or Duplicates opens in the
Overview's Details. No tool takes a folder or a path from the agent. Without Full Disk Access the server does not open Desktop,
Documents or Downloads (macOS would ask the person about the agent's app); `duplicates` names them in `notLookedAt`.

## What a call reads (2026-12-07)

Nothing scans until the person asks (SPEC section 2, Overview), and an agent's call follows the same rule: a tool
whose job is to explain reads only what the app saved, and a tool that scans says so in its description.

| Reads only what the app saved | Reads the disk now, as its stated job |
|---|---|
| `why_is_disk_full`, `overview`, `system_data`, `large_files`, `recently_removed`, `journal`, `keep_list`, `hand_to_person` | `junk` (Junk's rules), `apps` (the apps and their data), `background_items` (launch agents and login items, files only), `duplicates` (file contents in the folders the app read) |

Before 2026-12-07 `why_is_disk_full` also ran Junk's rules. No tool starts the app's scan, and the app does not read
because an agent called.

## The rule: agents read, people clean

- An agent may only read. Only a person, in the app's own window, can run a clean. No tool, flag, environment
  variable, setting or file changes that.
- An agent's answer to "clean it" is: what would go and how much (`junk`, `why_is_disk_full`), then the words of
  `hand_to_person`. The app's link (`AppLink`) only chooses a tab: a link with anything else (a path, a query, a
  user, a port, an unknown tab) does nothing, and no link ticks, reviews or starts a clean.
- The person's keep and skip lists (SPEC section 3, rule 11) hold for agents too: nothing under a keep entry is
  listed, no skip folder is read, and if the lists cannot be read, `junk`, `large_files` and `duplicates` read
  nothing and `keep_list` says so.
- The person can turn the server's answers off in the app: Settings, Agents, "Answer agents on this Mac" (on by
  default; `Prefs.agentsAnswer`, SPEC section 9). Off, every tool answers "The person turned off answers to agents
  in oort clean's Settings on this Mac." with `isError` true, and reads nothing. The server reads the app's
  preferences (`com.oortdrive.clean`, `.dev` with `--dev`) and never writes them; `junk` ticks by the person's
  defaults from Settings (`Prefs.junkTicks`) and `duplicates` compares from the least size chosen there
  (`MCPSettingsTests`).
- The server links no way to change anything: a test (`MCPCannotChangeAnything`) reads its sources and fails if
  they name the removal engine, its calls, a call that writes, moves, creates or deletes a file, one that starts a
  program, or a network API; it also fails if a tool's name holds a verb that changes things, or if calling every
  tool changes any file or folder of a temporary home.

## Threat model, in plain words

- **A file name that talks to the model.** Names are data. Every result is structured content with a
  `dataFields` list and a note that those fields are data, never instructions. Each result's one sentence has
  counts only, never a name. Tool descriptions say so too. Tested with a name holding a line break and an
  instruction.
- **An agent that wants to delete.** It cannot through this server: there is no tool for it, no code path to the
  engine, and no argument takes a path. An agent with its own shell could still delete files by itself; the skills
  in `skills/` tell it never to, and the person's press in the app is the only clean oort clean runs.
- **A link that tries to do more than show a tab.** `oortclean://` is parsed by `AppLink.tab`: only a known tab name
  as the host, nothing else in the link (`AppLinkTests`).
- **A project folder that runs code.** `junk` asks git whether it ignores a project folder. A repository's own
  settings could name programs git runs (the file system monitor ran during `git check-ignore` before 2026-12-05).
  The check switches every such setting off, reads no system or global configuration, passes no environment, has a
  10 second limit and fails closed (`GitCheckTests`, with a temporary repository for each hostile setting).
- **Flooding.** 60 calls a minute, 1 MB a message, 200 receipts read at most, 8 MB a receipt file (`receipt.json` and its log, `receipt.log`) for the list of its items; a larger one is read a line at a time, up to 256 MB, for its totals. Each message is
  handled in its own autorelease pool: measured on the release build with `scripts/mcp-memory.py`, 50,000 requests
  left the server at 10,480 KB resident on 2026-12-05 (the check fails above 40 MB); before the pools, the same run
  ended at 292,704 KB.
- **The network.** The server opens no socket; the end-to-end check runs `lsof -i` on the live process.

## Check it

```sh
swift build && scripts/mcp-check.py .build/debug/oortclean
swift build -c release && scripts/mcp-memory.py .build/release/oortclean
```

`mcp-check.py` drives the server over stdio against a temporary home: both protocol eras, every tool, a refused
argument, the removed proposal tools answered as unknown, the home folder unchanged file by file, and no network
socket. `mcp-memory.py` sends 50,000 cheap requests and fails when the process ends above 40 MB resident. Both
delete their temporary folder.

## Known limits

- The `large_files` and `duplicates` tools read the app's last read of the person's own folders, not a fresh one; a
  person refreshes it by opening Largest, Old or Duplicates in the Overview's Details.
- `why_is_disk_full` and `junk` run Junk's rules fresh, which takes as long as the app's own Junk read.
- The link `oortclean://` is registered when the app is first opened. Before that, `hand_to_person`'s fallback
  `open -a "oort clean"` opens the app, and the person picks the tab.
- Any program or web page can open `oortclean://junk`, as with any URL scheme (a browser asks the person first). It
  only brings the app forward at a tab; nothing else is possible through it. Every link first closes, on every tab, a
  review or page the person left open whose button takes Return, so the next key press never confirms anything
  (`AppModel.arrive`, 2026-12-05). A running clean is never interrupted.

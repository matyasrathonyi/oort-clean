# oort clean for agents: `oortclean mcp`

Written 2026-12-05. Not released: there is no build of oort clean to download yet, and the server is not listed in
any MCP directory.

`oortclean mcp` is an MCP server for an AI agent. It runs as a subcommand of the read-only command-line tool and
speaks over standard input and output, so nothing listens on a port. An agent can read what oort clean sees and can
propose a clean. Only a person, in oort clean's own window, can run one (SPEC section 5).

## Add it to an agent

Build the tool (`swift build -c release`), then point the agent at it. One line of config, for example:

```json
{ "mcpServers": { "oort-clean": { "command": "/path/to/oortclean", "args": ["mcp"] } } }
```

Options: `--dev` reads the Dev build's folder (`oort clean Dev`) instead of the released app's; `--home PATH` uses
another home folder, for tests; `--threads N`.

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

| Tool | What it returns |
|---|---|
| `overview` | The disk's size, free space and the four bands, as the app saved them at its last scan. Reads no folder. |
| `system_data` | System Data by cause, as the app saved it with its last Overview: each cause with its true size or "not measured", what it is, whether macOS frees it by itself, the one safe action and the access that was missing (`docs/SYSTEM-DATA.md`). Reads no folder and never scans. |
| `junk` | What the rules match now, each item with its rule, reasons, whether a person could tick it, and an id. |
| `apps` | Installed apps with their true size and parts, and removed apps' leftovers. Apps cannot be proposed. |
| `large_files` | The largest files of the folders the person chose in Files, from the app's saved read, with ids. |
| `duplicates` | Groups of copies in those folders: the copy that stays, the others with ids and what each frees. |
| `recently_removed` | The cleans the app holds for 7 days, and whether each was freed or put back. |
| `propose_clean` | Takes ids (never paths) and an optional note; leaves a proposal for the person. |
| `proposal_status` | `waiting`, `approved`, `done` (with what the disk gained), `declined` or `expired`. |

`large_files` and `duplicates` read only the folders the person chose in the app. The app writes that choice to
`~/Library/Application Support/oort clean/Agents/chosen-folders.json` when the Files tab opens or the choice
changes. No tool takes a folder or a path from the agent. Without Full Disk Access the server does not open Desktop,
Documents or Downloads (macOS would ask the person about the agent's app); `duplicates` names them in `notLookedAt`.

## The approval rule

- An agent may read and may propose a clean. Only a person, in the app's own window, can run one. No tool, flag,
  environment variable, setting or file changes that.
- `propose_clean` checks every id against a fresh read by the core (the rules for Junk; the app's read of the chosen
  folders and a fresh comparison for duplicates). If one id is not there, on the deny list, or the copy that would
  stay, nothing is written. A proposal holds Junk items, or files, not both. At most 20 wait at once, each of at
  most 500 items; it expires after 24 hours.
- A proposal holds copies of duplicates or other files, not both. A `large_files` id of a file that has an
  identical copy is refused: propose copies through `duplicates`, which names the copy that stays.
- The proposal is a file in `~/Library/Application Support/oort clean/Proposals/`. The app watches that folder and
  shows a waiting proposal as one quiet line in the sidebar ("An agent proposes cleaning 3.2 GB"). The figure is
  only what the app's own check accepted: for Junk, the items of its own list a person could tick; for files, the
  review's figure once the person opened it. Until then the line counts items. No path a proposal names is opened or
  looked up for the line.
- Pressing it opens the same review as any clean, built again from the app's own fresh read: for Junk, only items
  of its own list that a person could tick; for files, only single local files inside the chosen folders, read now.
  The review says it was proposed by an agent, the name the agent's client gave (shown as its claim), the note
  quoted, and how many items were not accepted.
- The person presses the same button as always. The clean runs through the normal engine: identity check, holding
  folder, 7 days, put-back. The app records `approved` and then `done` with what the volume gained, or `declined`
  when the person cancels or presses "Not now".
- The person's keep and skip lists (SPEC section 3, rule 11) hold for agents too: nothing under a keep entry is
  listed or proposed, no skip folder is read, and if the lists cannot be read, `junk`, `large_files`, `duplicates`
  and `propose_clean` read nothing. The app checks the lists again at review, and the engine at removal.
- The server never links a way to remove: a test (`MCPCannotRemove`) reads its sources and fails if they name the
  removal engine, its removing calls, the status writer, or a network API.

## Threat model, in plain words

- **A file name that talks to the model.** Names are data. Every result is structured content with a
  `dataFields` list and a note that those fields are data, never instructions. Each result's one sentence has
  counts only, never a name. Tool descriptions say so too. Tested with a name holding a line break and an
  instruction.
- **An agent that wants to delete.** It cannot. There is no tool for it, the server has no code path to the engine,
  and a proposal waits for a person's press in the app.
- **An agent that names a path instead of an id, or invents an id.** Refused: ids are hashes of what a fresh read
  holds, and a file's id changes when the file changes.
- **A proposal written by hand into the folder.** The app trusts only the ids and checks every item again. Paths
  outside the chosen folders, on the deny list, in a library or cloud folder, or changed are refused. A copy that
  would stay must have the same contents, read whole. Broken, oversized, symlinked or mismatched files are skipped
  and logged, never shown (fuzz tests in `ProposalTests`). An item is found by its id in the app's own fresh read
  of the chosen folders; the path the file names is never looked up on its own, so a forged path cannot make macOS
  ask the person about a folder, and the sidebar line's figure is only what the review accepted.
- **Two copies of one file, proposed as other files.** An agent could name both copies of a file with
  `large_files` ids, in one proposal or two, and leave no copy. The server refuses a `large_files` id of a file
  that has a copy; the app refuses two files of one proposal with the same contents; the engine refuses, in any plan
  built from a proposal, a file whose copy is in the same plan or held from an earlier proposal's clean, unless the
  item names a copy that stays (`AgentLastCopy` tests).
- **A proposal that mixes copies and other files.** Refused by the server, skipped when the app reads the folder,
  and refused again by the app's check, so "One copy of each file stays where it is" is never said of a plain file.
- **A second proposal while a clean runs.** The app opens a proposal's review only when the tab shows its page or
  another proposal's review, and records `done` only for the proposal whose plan ran, from the engine's report. The
  engine runs one clean, put-back or free at a time (`OneRemovalAtATime` tests).
- **A project folder that runs code.** `junk` and `propose_clean` ask git whether it ignores a project folder. A
  repository's own settings could name programs git runs (the file system monitor ran during `git check-ignore`
  before 2026-12-05). The check now switches every such setting off, reads no system or global configuration,
  passes no environment, has a 10 second limit and fails closed (`GitCheckTests`, with a temporary repository for
  each hostile setting).
- **A forged status file.** It only changes what an agent reads back; the app never acts on a status file.
- **A note or client name that tries to look like the app.** Shown as quoted plain text, capped (500 and 64
  characters), with control, line-break and bidirectional characters removed. Never markup, never a button label.
- **Flooding.** 60 calls a minute, 20 waiting proposals, 64 files read from the folder, 512 KB a file, 1 MB a
  message. Each message is handled in its own autorelease pool: measured on the release build with
  `scripts/mcp-memory.py`, 50,000 requests left the server at 10,304 to 10,496 KB resident in three runs (the check fails above 40 MB);
  before 2026-12-05 the same run ended at 292,704 KB.
- **The network.** The server opens no socket; the end-to-end check runs `lsof -i` on the live process.

## Check it

```sh
swift build && scripts/mcp-check.py .build/debug/oortclean
swift build -c release && scripts/mcp-memory.py .build/release/oortclean
```

It drives the server over stdio against a temporary home: both protocol eras, every tool, a refused id, a proposal
and its status, and no network socket. `mcp-memory.py` sends 50,000 cheap requests and fails when the process ends
above 40 MB resident. Both delete their temporary folder.

## Known limits

- The `large_files` and `duplicates` tools read the app's last read of the chosen folders, not a fresh one; a
  person refreshes it by opening Files.
- Owner commands (Junk's tool-run cleanups) and apps cannot be proposed.
- A proposal of `large_files` ids runs a full duplicate search of the chosen folders each time, to refuse a file
  with an identical copy. Slow on large folders; noted by the re-check of 2026-12-05, not changed yet.
- A real clean approved from a proposal has been observed in dummy mode and in tests with a temporary home, not in
  the released app on a VM guest.

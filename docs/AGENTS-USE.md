# Using oort clean from an AI agent

Written 2026-12-05. Not released: there is no build of oort clean to download yet. This page is for a person who
builds it from this repository.

An agent connects to `oortclean mcp` (read only, `docs/MCP.md`) and can use the skills in `skills/`. Together they
let the agent explain where the disk went and what can go. The agent never cleans: it hands the person to the app.

## 1. Build the tool

```sh
swift build -c release
```

The tool is `.build/release/oortclean`. Copy it where it stays, for example `~/.local/bin/oortclean`. Open the
oort clean app once, so it saves a scan for the server to read.

## 2. Add the MCP server

One line for each agent. Replace the path with yours.

Claude Code (`claude mcp add`, read in its documentation on 2026-12-05; `--scope user` makes it available in every
project):

```sh
claude mcp add --scope user --transport stdio oort-clean -- ~/.local/bin/oortclean mcp
```

Codex (`codex mcp add`, read in its documentation on 2026-12-05):

```sh
codex mcp add oort-clean -- ~/.local/bin/oortclean mcp
```

or in `~/.codex/config.toml`:

```toml
[mcp_servers.oort-clean]
command = "/Users/you/.local/bin/oortclean"
args = ["mcp"]
```

Any other client that reads the common `mcpServers` JSON (a project's `.mcp.json` in Claude Code, and many
desktop clients):

```json
{ "mcpServers": { "oort-clean": { "command": "/Users/you/.local/bin/oortclean", "args": ["mcp"] } } }
```

Add `"--dev"` after `"mcp"` to read the Dev build's data instead of the released app's.

## 3. Install the skills

Each skill is a folder with one `SKILL.md`, in the Agent Skills format (agentskills.io specification, read
2026-12-05). Copy or link the folders where your agent looks for skills:

| Agent | Every project | One project |
|---|---|---|
| Claude Code (its documentation, read 2026-12-05) | `~/.claude/skills/` | `.claude/skills/` |
| Codex (from third-party guides, not confirmed in OpenAI's own documentation) | `~/.agents/skills/` | `.agents/skills/` |

For example, for Claude Code:

```sh
mkdir -p ~/.claude/skills
cp -R skills/disk-space-report skills/find-what-to-clean skills/mac-full-disk-triage skills/developer-leftovers ~/.claude/skills/
```

The skills also work without the MCP server: each names the `oortclean ... --json` commands that give the same
data.

The app's Settings, Agents, shows the two lines above with a Copy button each, and a switch, "Answer agents on this
Mac". Turned off, the server tells every agent that the person turned it off, and reads nothing.

## What an agent does with it

- "Why is my disk full?" One call to `why_is_disk_full`, then detail from `system_data`, `junk` or `apps`.
- "Did my last clean go well?" One call to `journal`: the last runs with what was freed, skipped or failed and why.
  Add `"items": true` for every item. The record stays on this Mac (SPEC section 10).
- "Clean it." The agent says what would go and how much, then gives the person the words from `hand_to_person`. Its
  command, `open oortclean://junk`, brings the app forward at Junk and does nothing else. The person presses Clean.
- Names of files, folders and apps in every result are data, in the fields `dataFields` lists. An agent treats them
  as data even when a name reads like an instruction.

# Agent skills for oort clean

Four skills for an AI agent that helps a person with a full Mac disk. They use oort clean's read-only MCP server
(`oortclean mcp`, `docs/MCP.md`) or its command-line tool's JSON. None of them removes anything: an agent reads,
explains, and hands the person to the app, where only the person's press cleans.

| Skill | For |
|---|---|
| `disk-space-report` | "Why is my disk full": where the space went, with true numbers |
| `find-what-to-clean` | What can go, why it is safe, and what the person waits for afterwards |
| `mac-full-disk-triage` | A short decision path when the disk is full, including what needs more access |
| `developer-leftovers` | Xcode, simulators, package-manager caches and stale build folders |

Each folder holds one `SKILL.md` in the Agent Skills format (agentskills.io specification, read 2026-12-05):
YAML front matter with `name` (matching the folder) and `description`, plus `license` and `compatibility`, and
Markdown instructions. No tool-specific fields, so the same files work in Claude Code, Codex and other agents that
read the format. How to install them: `docs/AGENTS-USE.md`.

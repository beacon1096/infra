# rules/

Shared agent instructions, version-controlled with the flake.

`AGENTS.md` here is the single source. Home Manager (`modules/home/agent-docs.nix`
and `modules/home/coding-agent.nix`) combines it with generated per-host facts,
the installed CLI inventory, and `roles/<role>.md`, then wires the result into
Claude Code, Codex CLI, OpenCode, Pi, Antigravity, and Cursor Agent, plus
`~/.agents/docs/` and `/etc/beacoworks/agent/`.

To edit: change `AGENTS.md` or `roles/*.md` here, then rebuild. The target
files are read-only symlinks into the Nix store; do not edit them directly.

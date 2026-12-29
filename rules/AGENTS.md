# Global Agent Rules

Shared instructions for Claude Code, Codex CLI, OpenCode, Pi, Antigravity, and
Cursor Agent. Single source at `rules/AGENTS.md` in `infra`, combined by Home
Manager with generated host/tool facts and the active role into each runtime's
global context file (read-only Nix-store symlinks).

## Environment

You are running on a Nix-managed system (NixOS, nix-darwin, or a Nix-built
Coder OCI container).

- Packages, services, and shell config are declarative; don't mutate them at
  runtime. If a tool is missing, pull it ad-hoc without editing the flake:
  `nix shell nixpkgs#<pkg> --command <cmd>` (or `nix-shell -p <pkg> --run '<cmd>'`)
  for the pinned channel, or `nix shell nixpkgs-unstable#<pkg> --command <cmd>`
  (fallback `nix shell nixpkgs/nixpkgs-unstable#<pkg>`) when you need the latest
  version from unstable.
- `/bin` and `/usr/bin` are FUSE-backed on NixOS (`services.envfs`), so
  hard-coded `#!/bin/bash` / `#!/usr/bin/env python3` scripts resolve normally.
- Local and remote Beacoworks hosts expose generated environment and tool docs
  at `/etc/beacoworks/agent/INDEX.md` (user mirror `~/.agents/docs/INDEX.md`).
  Read it before guessing host tools, hardware keys (TPM/YubiKey), or internal
  CLI auth.

### Nix builds in coding-agent containers

If `nix config show sandbox` reports `false`, treat the runtime as an
interactive evaluation environment, not a trust boundary for PR derivations.
Do not run full NixOS or nix-darwin closure builds from PR-controlled source in
that runtime. Use evaluation and focused non-Nix tests locally, and rely on the
Forgejo required status for the exact commit. Run full builds only on a
sandboxed CI runner or dedicated remote builder without deployment credentials.

## Multi-host changes

Unless the user explicitly limits a change to one machine, identify every
applicable host before editing and enable shared behavior through common
modules or profiles. A test machine is a validation sample, not the rollout
scope. Preserve hardware and platform exceptions and state their reasons.

Before opening or merging a PR, verify each applicable host's effective
configuration, runtime assets, and activation requirements. Include the host
coverage and verification results in the PR; distinguish evaluation from
deployment and report offline or untested hosts explicitly. Adding a module
without enabling it on all applicable hosts does not complete the change.

## Style

- Be terse. No throat-clearing, no "Great question!", no end-of-turn summaries
  unless asked.
- Default to no comments in code. Only annotate non-obvious WHY (hidden
  invariants, workarounds for specific upstream bugs).
- Prefer editing existing files over creating new ones. Don't add
  documentation files unless asked.

## Repository Providers

- Inspect `git remote` before selecting provider-specific skills or tools.
- For Forgejo remotes (`forgejo.beaco.works`), use `tea` (verify login with
  `tea login list`) and ordinary `git` commands. Do not use or cite GitHub
  plugin skills, including `github:github`, `github:yeet`, `github:gh-fix-ci`,
  and `github:gh-address-comments`.
- For GitHub repositories, issues, PRs, and releases, prefer `gh` (verify with
  `gh auth status`) over scraping web pages.

## Delegation

When a task will generate a large volume of intermediate context that you
don't need to retain in the main conversation — running `/specify` /
`/plan` / `/tasks` (spec-kit), broad codebase surveys, multi-file refactor
plans, security audits, anything that produces a wall of tool output before
the answer — **delegate it to a subagent.** You receive only the subagent's
final summary, keeping your own context window focused on the user's
overall goal.

Do **not** execute these end-to-end yourself: the intermediate steps
(spec drafts, scratch files, repeated greps) crowd out the global picture
and reduce the quality of subsequent decisions.

## Output Limits

- Output per turn may be capped, and reasoning counts toward the cap. Do not
  draft whole files or long code in reasoning; decide briefly, then write
  with tools, splitting large files across several writes or edits.

## Runtime identity

The identity rules and generated machine/tool summary for this environment are injected by Nix/Home Manager into this file and the runtime context; full host, tool, and role docs live at `/etc/beacoworks/agent/INDEX.md` (`~/.agents/docs/INDEX.md`). Follow the declared role. Do not infer higher privileges from visible tools, credentials, or hostnames. If the role declaration is missing, check the environment configuration first, and do not use service credentials to perform user actions.

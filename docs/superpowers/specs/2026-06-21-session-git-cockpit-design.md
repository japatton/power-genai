# Session Git Cockpit — Design

**Date:** 2026-06-21
**Status:** Approved (brainstorm). Next: implementation plans (writing-plans), built in 3 sub-plans.
**Roadmap position:** Sub-project 2 of the git-managed-sessions effort.
1. Git engine (pure PowerShell) — **DONE** (specs/plans `2026-06-21-git-engine-*`).
2. **This spec — session git cockpit** (wire the engine to the session repo: `/git` surface + status in header/sidebar).
3. Checkpoints (snapshot conversation + workspace).
4. AI drafts → human approves → apply + commit.

## Problem

The pure-PowerShell git engine (sub-project 1) can read any repo and do full core porcelain, but it
is internal — no user surface. Sessions already bind a `WorkingDir`. The cockpit exposes git from the
REPL, scoped to the active session's repo, so a user can manage their codebase (status/diff/log/commit/
branch/checkout) without leaving PowerGenAI and **without `git.exe` installed** — which matters on the
IL5 target. It also surfaces git state in the TUI (header + sidebar) and fixes the latent bug where the
existing skill git-context runs in the host cwd instead of the session dir.

## Goals

- A `/git <subcommand>` command driving the engine against `$script:genAISessionWorkingDir`, with
  colorized output via the dual-mode sink.
- Subcommands: `status`, `log`, `diff`, `add`, `commit`, `branch`, `checkout`, `init`.
- Bare `/git commit` drafts a commit message with AI (human-confirmed); `-m` skips AI.
- Always-on TUI git state: a header branch+dirty span and a per-session sidebar dirty indicator,
  throttled like the battery probe.
- Repoint `Get-GenAISkillContext`'s git collectors to the engine + session dir (fixes the cwd bug,
  removes the `git.exe` dependency).

## Non-goals

- Network / remotes (push/pull/clone/fetch) — the engine has none.
- Merge/rebase/stash/tag/reset commands.
- Checkpoints and the AI-apply-code flow (sub-projects 3 and 4).
- A full TUI git panel/pane (only the header span + sidebar dot).

## Decisions (resolved in brainstorm)

1. **Generic `/git` dispatcher** (not curated per-op commands).
2. **Both** always-on surfaces: header git span + sidebar dirty dot.
3. **Bare `/git commit` → AI-drafted, human-confirmed** message.
4. **Repoint** the skill git-context to the engine + session dir.

## Architecture

Built in three independently-mergeable plans. All new user code is `Public/` (the command) +
`Private/` (formatters, probes); the engine (`Private/GenAIGit*.ps1`) is reused unchanged.

### Plan 1 — `/git` dispatcher + formatters

- `Public/Invoke-GenAIGitCommand.ps1` — parses `$CommandInput` into a subcommand + args; resolves the
  repo as `$script:genAISessionWorkingDir`; dispatches to the engine; formats output via
  `Write-GenAIOutput`. Self-registers `/git` (Action). For any subcommand except `init`, if
  `Test-GenAIGitRepo` says it isn't a (supported) repo, print "Not a git repository — run `/git init`."
  and return.
  - `status` (default): branch line + staged (green) / unstaged (red) / untracked (theme-colored)
    from `Get-GenAIGitStatus`.
  - `log [n]`: `Get-GenAIGitLog -Max <n=15>` → `shortid · yyyy-MM-dd · subject`.
  - `diff [path]`: `Get-GenAIGitDiff` per changed path (or the given path); color `+`/`-`/`@@`.
  - `add <paths | .>`: stage via `Add-GenAIGitFile`; `.` stages all non-ignored working files
    (`Get-GenAIGitWorkingFile`) plus deletions reflected.
  - `commit [-m "msg"]`: with `-m`, `New-GenAIGitCommit -Message`; bare → AI draft (Plan 2). Identity
    from a resolvable default (e.g. `$env:USERNAME` + a localhost email) until a config surface exists.
  - `branch [new <name> | rm <name>]`: `Get-/New-/Remove-GenAIGitBranch`.
  - `checkout <ref> [path]`: `Restore-GenAIGitTree`; if the working tree is dirty
    (`Get-GenAIGitStatus`), confirm via `Read-GenAIPrompt` before clobbering.
  - `init`: `Initialize-GenAIGitRepo`.
- `Private/Format-GenAIGitStatusLine.ps1` (+ siblings as needed) — **pure** formatters mapping engine
  records to colored line arrays (theme roles via `Get-GenAIThemeConsoleColor`). Unit-tested.

### Plan 2 — AI commit message + git-context repoint

- A staged-diff builder (cockpit helper): for each `Get-GenAIGitStatus` staged entry, diff the HEAD
  blob vs the index blob (engine `Get-GenAIGitDiffLine`) into one text blob.
- Bare `/git commit`: build staged diff → `Protect-GenAISensitiveText` → send through
  `Invoke-GenAIRestCall` (provider choke point; model from `Get-GenAIDefaultModel`) for a concise
  message → show via `Read-GenAIPrompt` to **edit/confirm** → `New-GenAIGitCommit -Message`. Never
  commits without confirmation; only a *message* is generated, never code. Falls back to "supply -m"
  when there are no staged changes, offline, or on a non-http provider.
- `Private/Get-GenAISkillContext.ps1` (MODIFY): replace the three `& git …` collectors with engine
  calls scoped to `$script:genAISessionWorkingDir` — `git-status` → formatted `Get-GenAIGitStatus`;
  `git-diff` → working-vs-index diff; `git-diff-staged` → HEAD-vs-index staged diff. `repo-tree`
  unchanged except it should honor the session dir. Removes the `git.exe` dependency.

### Plan 3 — header span + sidebar dirty dot

- Header: `Update-GenAITuiHeader` (MODIFY) computes a git span for the active session on a **30s
  throttle** (`$script:genAIGitProbe = @{ At; RepoPath; Status }`, mirroring `$script:genAIBatteryProbe`):
  `⎇ <branch> ●<N>` when dirty (N = staged+unstaged+untracked) / `⎇ <branch> ✓` when clean; color by
  state; empty when the session dir isn't a repo. Rendered in the header info line by
  `Format-GenAITuiHeaderPanel` (no height/geometry change — it joins the existing info text).
- Sidebar: `Get-GenAITuiSessionItems` (MODIFY) adds a `Dirty` bool per session (throttled/cached
  per repo path); `Format-GenAISessionSidebar` (MODIFY) renders a colored `●` for dirty sessions.

## Data flow

`/git commit` (bare): `Invoke-GenAIGitCommand` → staged-diff builder (engine) → redact → gateway draft
→ `Read-GenAIPrompt` confirm/edit → `New-GenAIGitCommit`. Header: TUI loop → `Update-GenAITuiHeader`
→ (throttled) `Get-GenAIGitStatus` on the active session dir → `State.Header.GitText/GitRole` →
`Format-GenAITuiHeaderPanel`.

## Error handling

- Not-a-repo, unknown subcommand, bad args → a single clear line (no throw). Engine throws are caught
  and printed.
- Dirty-tree `checkout` requires confirmation.
- AI commit: empty staged set / offline / non-http provider → instruct to use `-m`. Gateway errors are
  caught and reported; nothing commits.

## Performance

`Get-GenAIGitStatus` hashes working files, so probing is non-trivial. Mitigations: 30s throttle + a
per-repo cache for the header (active session only, probed live); sidebar dirtiness refreshed on the
same throttle and may be capped/lazy for large repos. The header span degrades to branch-only or empty
rather than blocking the render. This is the main risk; revisit with a lighter dirty fast-path if a
large repo lags.

## Governance (IL5)

- `/git` runs only **human-typed** subcommands against the session repo via the pure-PowerShell engine
  — no shell-out, no model output executed (same rule as `!`/`/run`).
- The AI commit-message path generates only a *message*, through the provider choke point
  (`Invoke-GenAIRestCall`), with secret redaction, and **never commits without human confirmation**.
  No generated code is ever executed.
- All AI calls go through the one provider layer; model id from `(Get-GenAIDefaultModel)`.

## Testing

- Dispatcher: arg parsing + routing unit-tested (`InModuleScope`), engine calls mocked where needed;
  formatters are pure and unit-tested against engine record shapes.
- AI commit: mock `Invoke-GenAIRestCall` (draft) and `Read-GenAIPrompt` (confirm); assert the staged
  diff is built + redacted and that no commit happens without confirmation.
- Git-context repoint: cross-validate the engine-backed collectors against real `git` output
  (skip-if-no-git), and assert they run against the session dir (not host cwd).
- Header/sidebar: pure TUI-state tests (the probe cache + render), no real probing in CI.
- No new network/host dependencies in tests; the engine is already git-cross-validated.

## Deploy boundary (IL5)

All cockpit code is `Public/` + `Private/` (+ the engine) → ships. Tests and docs are dev-only. No
external binary; the engine needs no `git.exe` at runtime.

## Out of scope / future

Remotes/network, merge/rebase/stash/reset, a full TUI git panel, per-repo identity config, the
checkpoints and AI-apply sub-projects.

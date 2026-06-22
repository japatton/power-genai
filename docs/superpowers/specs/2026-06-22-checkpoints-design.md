# Session Checkpoints — Design

**Date:** 2026-06-22
**Status:** Approved (brainstorm). Next: implementation plans (writing-plans), built in 2 sub-plans.
**Roadmap position:** Sub-project 3 of the git-managed-sessions effort.
1. Git engine (pure PowerShell) — DONE.
2. Session git cockpit — DONE.
3. **This spec — checkpoints** (snapshot conversation + workspace together; roll back both).
4. AI drafts → human approves → apply + commit.

## Problem

A session bundles a conversation and a working directory. `/rewind` undoes recent conversation turns
but nothing brings the *workspace* back. Users want a named snapshot of both — conversation **and**
files — that they can restore as a unit, so they can experiment freely and roll back. The pure-PowerShell
git engine (sub-project 1) gives content-addressed storage to make workspace snapshots cheap and
dedup-friendly, with no `git.exe`.

## Goals

- `/checkpoint save [label] | list | restore <id> [-Files|-Chat] | rm <id>` (bare → `list`).
- A checkpoint captures the current conversation **and** a snapshot of the session's working-dir files.
- Restore brings back both by default; `-Files` (workspace only) and `-Chat` (conversation only) narrow it.
- Workspace snapshots live in a **separate per-session store** that never touches the user's repo and
  works even when the working dir is not a git repo.
- The save path is a reusable helper so future auto-checkpoints (before `/git checkout`, before the
  AI-apply flow) can call it.

## Non-goals

- Auto-checkpointing triggers (manual only this sub-project; the helper is reusable for later).
- Deleting files that appeared after a snapshot on restore (restore is **additive**; a `-Clean` variant
  is future).
- Cross-session or remote checkpoints; branching/merging checkpoints; diffing two checkpoints.
- The AI-apply-code flow (sub-project 4).

## Decisions (resolved in brainstorm)

1. **New `/checkpoint` family** (keep `/rewind` as conversation-only undo).
2. **Restore both, selectable** (`-Files` / `-Chat` narrow the default "both").
3. **Manual now, auto later** (reusable save helper; no auto triggers yet).
4. **Separate per-session checkpoint store** under `%APPDATA%\PowerGenAI\Sessions\<safe>\checkpoints\`.

## Architecture

Built in two independently-mergeable plans. New code is `Private/` (snapshot layer) + `Public/` (the
command). The engine (`Private/GenAIGit*.ps1`) is reused unchanged.

### Storage model

- **Checkpoint store:** an engine-managed git repo at `<checkpointDir>` = the active session's
  registry folder + `checkpoints` (resolved by a new `Get-GenAICheckpointPath`, mirroring
  `Get-GenAISessionPath`, with a `-Root` for tests). `Initialize-GenAIGitRepo` scaffolds it on first
  save. Workspace snapshots are commits in this store; its HEAD/index track the latest snapshot, so
  successive saves chain as commit parents.
- **Index:** `<checkpointDir>\index.json` — a list of records
  `@{ Id<int>; Label<string>; Created<string ISO>; Commit<40hex in store>; FileCount<int>; Messages<array> }`.
  `Id` is a per-session monotonic counter. `Messages` is the captured conversation (same shape sessions
  persist). Read/written by small helpers (`Get-GenAICheckpointList`, `Add-GenAICheckpointRecord`,
  `Remove-GenAICheckpointRecord`), pure where possible; IO confined to the checkpoint dir.

### Plan A — snapshot layer (`Private/`)

- `Get-GenAICheckpointPath -SessionName <name> [-Root <dir>]` → the checkpoint dir for a session
  (store + index live here).
- `Save-GenAIWorkspaceSnapshot -WorkingDir <dir> -StorePath <dir> -Message <string>` → commit id.
  Ensures the store repo exists; enumerates working-dir files with `Get-GenAIGitWorkingFile -RepoPath
  $WorkingDir` (honors `.gitignore`, skips `.git`); writes each file's bytes as a blob into the store
  (`Write-GenAIGitObject -RepoPath $StorePath`); stages them with `Write-GenAIGitIndex -RepoPath
  $StorePath`; commits with `New-GenAIGitCommit -RepoPath $StorePath` (tree from index, parent from the
  store HEAD). Mode `100644` for all files (exec bit not tracked on Windows). Returns the commit id.
- `Restore-GenAIWorkspaceSnapshot -WorkingDir <dir> -StorePath <dir> -CommitId <40hex>` → `$null`.
  Reads the commit's tree (`ConvertFrom-GenAIGitCommit` + `Expand-GenAIGitTree` against the store);
  for each blob, `Get-GenAIGitObject` from the store and write the bytes to `<WorkingDir>\<path>`
  (creating directories). **Additive** — does not delete working-dir files absent from the snapshot.
- Index helpers as above (`index.json` read/write + record add/remove + next-id).

### Plan B — `/checkpoint` command (`Public/`)

- `Public/Set-GenAICheckpoint.ps1` — parses the subcommand + args, resolves the active session's
  checkpoint dir and `$script:genAISessionWorkingDir`, dispatches, and prints via `Write-GenAIOutput`.
  Self-registers `/checkpoint` (Action).
  - `save [label]`: `New-GenAICheckpoint` — snapshot the workspace, capture `@($script:genAIChatHistory)`,
    append an index record; report the new id + file count. (`New-GenAICheckpoint` is the reusable
    helper future auto-checkpoints call.)
  - `list` (default): show each checkpoint — `id  created  files=N  label`, newest first.
  - `restore <id> [-Files|-Chat] [-Force]`: confirm via `Read-GenAIPrompt` unless `-Force` (restore
    overwrites working files). Default restores both: `Restore-GenAIWorkspaceSnapshot` + set
    `$script:genAIChatHistory` from the record, reset `$script:genAIClaudeSessionId`, and
    `Save-GenAIActiveSession`. `-Files` skips the conversation; `-Chat` skips the workspace.
  - `rm <id>`: confirm, then remove the index record (objects are left in the store; harmless).
- A pure formatter for the `list` output (`Format-GenAICheckpointList`), unit-tested.

## Data flow

`/checkpoint save "wip"` → `New-GenAICheckpoint` → `Save-GenAIWorkspaceSnapshot` (working dir → store
commit) + capture conversation → `Add-GenAICheckpointRecord` (index.json). `/checkpoint restore 3` →
read record → confirm → `Restore-GenAIWorkspaceSnapshot` (store → working dir) + restore conversation +
`Save-GenAIActiveSession`.

## Error handling

- No active session / no working dir → clear message, no-op.
- Unknown id, empty checkpoint list, bad args → one clear line, no throw.
- Restore overwrites → `Read-GenAIPrompt` confirm (unless `-Force`); aborts on decline.
- Engine/IO errors caught and reported; a failed save leaves the index unchanged.

## Performance

`Save-GenAIWorkspaceSnapshot` hashes every non-ignored working-dir file each save (dedup saves storage,
not hashing). Acceptable for manual checkpoints. Flagged; revisit with a stat/mtime fast-path if a large
repo lags. Restore reads only the snapshot's blobs.

## Governance (IL5)

- Purely local snapshots via the pure-PowerShell engine — no `git.exe`, no network, no model output
  executed. Restore is human-initiated and confirmed.
- The checkpoint store + index live under `%APPDATA%\PowerGenAI\Sessions\<safe>\checkpoints\` (the same
  registry tree as sessions), never under the deploy target.

## Testing

- Snapshot layer: `Save`→`Restore` round-trip on `TestDrive` (a working dir + a store dir), incl. nested
  paths and a modify-then-restore; index read/write/next-id; **no git.exe** (the engine is pure).
- Command: subcommand parse/dispatch; `save` creates a record + store commit; `list` formatter (pure);
  `restore` default vs `-Files`/`-Chat` (conversation set only when appropriate), confirm gate (mock
  `Read-GenAIPrompt`); `rm` removes the record. Mock `Write-GenAIOutput`; build state on `TestDrive`.
- No new network/host dependencies; the engine is already git-cross-validated.

## Deploy boundary (IL5)

All checkpoint code is `Public/` + `Private/` (+ the engine) → ships. Tests and docs are dev-only. The
store/index are runtime data under `%APPDATA%`, not part of the module.

## Out of scope / future

Auto-checkpoint triggers, `-Clean` (delete-extras) restore, checkpoint diffing/pruning/GC, cross-session
or remote checkpoints, and the AI-apply sub-project.

# Warm-Path Performance — Design

**Date:** 2026-06-22
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Source:** PR #2 of the performance audit (`docs/perf-review-2026-06-22.md`) — the per-turn / session / checkpoint warm-path findings. (PR #1, the git-engine byte cache + .gitignore hoist, is merged. The TUI render PR, audit theme #3, is deferred until the open TUI render bug is fixed.)

## Problem

Four small, behavior-preserving inefficiencies remain on warm paths: an O(n^2) array `+=` when trimming outbound history each turn, an O(n^2) `+=` normalizing messages on session load, a 16-entry color table rebuilt on every classic-render color lookup, and the working tree walked twice per checkpoint save. None is on the TUI render hot path, so all are safe to fix without touching the subsystem affected by the open render bug.

## Goals

- Replace the two `+=` accumulation loops with single-allocation builders (`[List[T]]` / array-capture).
- Cache the immutable console-color reference table so it is built once, not per call.
- Walk the working tree once per checkpoint save instead of twice.
- Preserve behavior exactly; keep existing suites green and add targeted coverage.

## Non-goals

- The TUI render/wrap-cache, stream-line guard, gradient memo, and per-line regex hoist (audit theme #3) — deferred until the TUI render AV bug is resolved (same subsystem, untestable on the affected host right now).
- The low-value hygiene sweep (remaining cold `+=`, non-git hex, pipeline-in-loop).
- Any change to the console-color table's contents or to function return contracts.

## Decisions (resolved in brainstorm)

1. **Scope = the four warm-path findings**, all pure and unit-testable, no TUI entanglement.
2. **Console-color table cached as a shared reference** — it is a documented pure reference table (read-only by every caller), so one cached array is safe; reset on `/reload`. This transitively fixes the two dependent findings with no edit to those functions.
3. **`Save-GenAIWorkspaceSnapshot` keeps returning the commit-id string** (tests assert `^[0-9a-f]{40}$`); the file-reuse is a new optional parameter, not a return-shape change.
4. **Out of scope (YAGNI):** the extra name-HashSet in `Get-GenAIThemeConsoleColor`'s uncommon fallthrough (audit rated low; the common path does not hit it). `$keep` in `Limit-GenAIHistory` is already a `HashSet[int]` (O(1) `Contains`) - unchanged.

## Architecture

Four isolated edits across four `Private/` files, each independently testable.

### 1. `Private/Limit-GenAIHistory.ps1` - reassembly builder

The reassembly loop (currently lines 71-75) builds `$result = @()` and appends with `+=` (O(n^2)).
Replace with a `[System.Collections.Generic.List[object]]`, `.Add` in the same original-order loop, and
`return $result.ToArray()`. `$keep` stays a `HashSet[int]`. Output is the kept messages in original
order - identical to today (single-element arrays unwrap on return exactly as before).

### 2. `Private/Import-GenAISession.ps1` - message normalize

Lines 28-29 build `$messages = @()` and `+=` each normalized message (O(n^2)). Replace with an
array-capture:
`$messages = @(foreach ($m in @($obj.Messages)) { @{ role = [string]$m.role; content = [string]$m.content } })`.
The `@(...)` wrap keeps `Messages` an array for 0/1/many - identical to today. The `@($obj.Messages)`
inner wrap preserves single-element/`$null` safety.

### 3. `Private/Get-GenAIConsoleColorTable.ps1` - lazy cache

Wrap the 16-entry literal in a module-scoped lazy cache:
`if ($null -eq $script:genAIConsoleColorTable) { $script:genAIConsoleColorTable = @( ... ) }; return $script:genAIConsoleColorTable`.
Built once per session, reset on `/reload`. The table is pure reference data (RGB + SGR + name); all
callers read only. `ConvertTo-GenAINearest16` and `Get-GenAIThemeConsoleColor` are unchanged and
benefit transitively.

### 4. `Private/New-GenAICheckpoint.ps1` + `Private/Save-GenAIWorkspaceSnapshot.ps1` - single walk

- `Save-GenAIWorkspaceSnapshot`: add an optional `[AllowEmptyCollection()][string[]]$Files` parameter.
  Inside, `$fileList = if ($PSBoundParameters.ContainsKey('Files')) { $Files } else { @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir) }`,
  then iterate `$fileList`. Standalone callers keep working via the fallback walk. Return value
  (commit-id string) unchanged.
- `New-GenAICheckpoint`: walk once - `$files = @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir)`,
  `$fileCount = $files.Count`, and pass `-Files $files` to `Save-GenAIWorkspaceSnapshot`.

## Data flow

Per turn: `Invoke-GenAIChatTurn` -> `Limit-GenAIHistory` -> single-pass reassembly. Per session load:
`Import-GenAISession` -> single array-capture normalize. Per classic-render color lookup:
`Get-GenAIThemeConsoleColor`/`ConvertTo-GenAINearest16` -> cached table. Per checkpoint:
`New-GenAICheckpoint` -> one `Get-GenAIGitWorkingFile` walk -> `Save-GenAIWorkspaceSnapshot -Files`.

## Error handling

No new failure modes. The history/session builders produce the same values; an empty input yields an
empty array as before. The color-table cache holds immutable data. The snapshot `-Files` fallback
preserves the standalone path; an empty file list snapshots an empty tree exactly as a no-files walk
does today.

## Performance

Two O(n^2) loops become O(n) (bounded n, but free wins on real per-turn / per-load paths). The color
table allocates 16 hashtables once per session instead of per color lookup. Checkpoint saves do one
working-tree walk instead of two (each already cheaper after PR #1).

## Governance / deploy (IL5)

All edits are `Private/` plus one optional parameter on a private function. Pure PowerShell, no new
binaries, ships to IL5. No model calls, no execution. The color-table cache holds only static
reference data.

## Testing

- **`Limit-GenAIHistory`:** keep `Private.LimitHistory.Tests.ps1` green; the reassembly is covered by
  its existing over-budget cases (order + membership). Add an assertion that multiple kept messages
  come back in original order if not already present.
- **`Import-GenAISession`:** keep the session import tests green (0/1/many messages still normalized
  to `@{ role; content }` arrays).
- **`Get-GenAIConsoleColorTable`:** new `tests/Private.ConsoleColorTable.Tests.ps1` - the table has 16
  entries with the expected names/Sgr; two calls return identity-stable content (same reference); the
  nearest-16 quantizer still resolves known colors. Keep the theme/color-map suites green.
- **Checkpoint single-walk:** new test asserting `Save-GenAIWorkspaceSnapshot -Files <list>` snapshots
  exactly that list **without** calling `Get-GenAIGitWorkingFile` (mock it, assert 0 invocations), and
  that `New-GenAICheckpoint` invokes `Get-GenAIGitWorkingFile` exactly once (mock + `Should -Invoke -Times 1`).
  Keep `Private.WorkspaceSnapshot.Tests.ps1` (commit-id `^[0-9a-f]{40}$`) and the checkpoint suites green.
- Full Pester suite + `./build.ps1 -Task Lint` (0 Error-severity) at the end. Tests use `TestDrive`
  and mocks only - no network, no host, no real user data.

## Out of scope / future

The TUI render PR (theme #3) once the render bug is fixed; the hygiene sweep; the
`Get-GenAIThemeConsoleColor` name-HashSet.

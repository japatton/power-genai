# Orchestrator — Single-active-task semantics — Design

**Date:** 2026-07-01
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/task-single-active` (off `main`).

## Context (orchestrator roadmap)

The `/task` store (sub-project 1, merged `8a2dedc`) and the planner (sub-project 2, merged `6addd5b`)
gave PowerGenAI a durable Task registry (`%APPDATA%\PowerGenAI\Tasks\<safe>\task.json` +
`task-audit.jsonl`). A Task carries a `Status` ∈ `new | active | paused | done | abandoned`. This is a
small **correction to the active-task semantics** the store shipped with — not a new sub-project.

## Problem

Today `Switch-GenAITaskTo` (the one choke point that selects a task — used by both `/task new` and
`/task switch`) bumps `LastUsed`, sets `$script:genAITaskActive`, and saves, but **never changes
`Status`**. Combined with `/task new` stamping `Status='active'` on every new task, the on-disk store
can hold **several tasks all marked `active`** at once. "Active" then means two different things — the
one selected in memory vs. every task whose stored `Status` is `active` — and `Get-GenAITaskList`'s
active-first sort surfaces all of them. The orchestrator's later sub-projects (step runner, auto-verify)
need one unambiguous "the task I am working on," so we make **at most one task `active` at a time**.

## Decision (resolved in brainstorm)

**Activate on select; pause the prior; leave finished alone.** Selecting a task splits by whether the
target is in a terminal state:

- **Target is non-terminal** (`new` / `paused` / `active`): it becomes the single `active` task, and any
  **other** task currently stored as `active` is demoted to `paused`.
- **Target is terminal** (`done` / `abandoned`): it is selected for viewing only — its status is left
  unchanged and the currently-active task is **not** disturbed. (So "selected" and "the active task" may
  legitimately differ while you are viewing a finished task.)

Invariant: **≤ 1 task with `Status='active'` on disk**, always.

## Architecture

All logic lives in the existing select choke point, **`Switch-GenAITaskTo`** (`Public/Set-GenAITask.ps1`).
No new command, no new file. Because `/task new` and `/task switch` both route through it, both inherit
the single-active behavior for free.

### `Switch-GenAITaskTo -Task $Task` (changed)

Pure-copy discipline is preserved (the SP1 fix that stopped it mutating its input stays): it computes
snapshots via `Set-GenAITaskState`, never assigning onto `$Task`.

```
$now = (Get-Date).ToString('o')
$terminal = ([string]$Task.Status -in @('done','abandoned'))
if (-not $terminal) {
    Suspend-GenAIOtherActiveTasks -ExceptName ([string]$Task.Name) -Now $now  # single-active
    $snap = Set-GenAITaskState -Task $Task -Status 'active' -Now $now         # activate the target
} else {
    $snap = Set-GenAITaskState -Task $Task -Now $now                          # select only; keep status
}
$script:genAITaskActive = $snap
Save-GenAITask -Task $snap
```

**`Suspend-GenAIOtherActiveTasks -ExceptName <name> -Now <iso>`** (new, `Private/`): scans
`Get-GenAITaskList`, and for each task whose `Status='active'` and `Name` differs from `-ExceptName`,
snapshots it to `paused` (`Set-GenAITaskState`), saves it, and appends an `auto-paused` audit record. Pure
registry + audit IO; executes nothing. Called by `Switch-GenAITaskTo` (non-terminal path) and `resume`.

### `/task new` (one-line cleanup)

`New-GenAITaskRecord` returns `Status='new'`; the current code then sets `$rec.Status = 'active'` before
calling `Switch-GenAITaskTo`. That line becomes redundant — Switch now activates a non-terminal target —
so it is removed. The audit `created` record is unchanged.

### `resume` also enforces exclusivity (self-healing)

`resume` is an *activation*, so it must uphold the invariant too — otherwise a **legacy registry** that
already holds several `active` tasks (this feature post-dates the store, so such data exists on deployed
boxes) could keep two active via `pause` then `resume`. To keep this DRY, the demote-others loop is
extracted into a small helper **`Suspend-GenAIOtherActiveTasks -ExceptName <name> -Now <iso>`** (pauses
every stored-`active` task except the named one, audited `auto-paused`). Both `Switch-GenAITaskTo`'s
non-terminal path and the `resume` subcommand call it. `resume` keeps its existing **force-activate**
semantics (it revives the selected task from *any* prior status, including `done`/`abandoned`) and simply
gains the demote-others step before activating. The result is self-healing: any activation — new, switch,
or resume — leaves exactly one `active` task.

### Untouched paths

`/task pause | done | abandon` still act on the selected task via `Set-GenAITaskState` and are left as-is:
each only ever *reduces* the active count, so none can break the invariant.

## Data flow

`/task new` / `/task switch` → `Switch-GenAITaskTo` → [non-terminal only] `Get-GenAITaskList` →
`Set-GenAITaskState -Status 'paused'` + `Save-GenAITask` + `Add-GenAITaskAuditRecord 'auto-paused'` for
each other active task → `Set-GenAITaskState` (Status `active` if non-terminal, unchanged if terminal) →
set `$script:genAITaskActive` → `Save-GenAITask`.

## Error handling / edge cases

- **No other active tasks:** the demote loop iterates zero matches; behaves exactly like today plus the
  target-activation.
- **Switching to the already-active task:** the `Name -ne` guard skips self; the target is re-activated
  (idempotent) and re-saved with a fresh `LastUsed`.
- **Switching to a `done`/`abandoned` task:** no demotion, status preserved — the prior active task stays
  active on disk while the terminal task is merely selected for viewing.
- **Registry read cost:** `Get-GenAITaskList` reads every `task.json`; the store is small (a handful of
  tasks), so a full scan per switch is acceptable (same cost as `/task list`).

## Governance / deploy (IL5)

Pure registry data + audit writes; **executes nothing**. `VerifyCommand`, `Goal`, and model output remain
inert. Ships to IL5 with the rest of `Public/`.

## Testing

Pester, `InModuleScope PowerGenAI`, `Get-GenAITaskPath` mocked to a `TestDrive` registry; no network, no
host. New/extended cases:

1. **Switch to a non-terminal task demotes the prior active.** Seed task A `active` and task B `paused`
   on disk; `Switch-GenAITaskTo -Task B` (or `/task switch B`). Assert via `Import-GenAITask`: B is now
   `active`, A is now `paused`, and `$script:genAITaskActive.Name` is B.
2. **Switch to a terminal task selects without disturbing the active one.** Seed A `active` and D `done`;
   switch to D. Assert D stays `done`, `$script:genAITaskActive.Name` is D, and A is **still** `active`.
3. **`/task new` while another task is active demotes it.** With A `active` on disk, create task B
   (mock `Read-GenAIPrompt` for goal/dir/verify). Assert B is `active`, A is `paused`.
4. **`auto-paused` audit line written** for the demoted task (assert the `task-audit.jsonl` gains an
   `auto-paused` event for A).
5. **Idempotent self-switch:** switching to the already-active task leaves it `active` (one active task,
   no spurious demotion of itself).
6. **`resume` enforces single-active (legacy self-heal).** Seed A `active` and B `active` (a pre-feature
   multi-active registry); select B and `/task pause` it, then `/task resume`. Assert B is `active`, A is
   demoted to `paused`, and `$script:genAITaskActive.Name` is B.

Full Pester suite + PSScriptAnalyzer: **0 Error-severity**.

## Out of scope / future

Acting on tasks (step runner = sub-project 3), approved auto-verify (4), autonomy (5). No change to the
sort order, the `/task list` display, or the audit schema beyond the new `auto-paused` event.

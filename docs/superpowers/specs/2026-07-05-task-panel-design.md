# Orchestrator UX polish 1: live TUI task panel — Design

**Date:** 2026-07-05
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/task-panel` (off `main`).

## Context

The orchestrator (`/task` — plan → run → verify) is the app's flagship, but its state is only visible
by typing `/task show`/`/task list`. This is the first of a sequenced "polish the experience" initiative,
focused on the orchestrator: a **live, glanceable task panel in the TUI**, plus one naturally-coupled nit
(consistent step numbering). Later passes (interactive cockpit, run-output vocabulary, in-the-moment chat
control, rich markdown, discoverability) are separate and out of scope here.

## Decisions (from brainstorming)

- **Focus:** orchestrator UX. **Centerpiece:** a live task panel.
- **Placement:** the existing session-sidebar column, mode-switched — `Ctrl+S` shows sessions, `Ctrl+T`
  shows the active task. One column, one width calc (no second panel).
- **Behavior:** view-only live read-out (no selection/focus/act-on-step semantics — lowest risk on the
  crash-prone TUI layer, reuses the session-sidebar render path).
- **Scope:** the panel **plus** standardizing step numbering on 1-based across the panel, `/task show`,
  and `/task run`. **Auto-switch on run** and a **`/task panel`** command are both in.

## Goals

- A live, view-only panel that shows the active task's name, status, progress, and per-step statuses,
  updating as `/task run`/`run all` advances.
- Reuse the session-sidebar column and its plumbing; keep the whole panel "brain" pure and unit-tested.
- Consistent 1-based step numbers everywhere a user sees them.
- No execution, no new gates, no writes — a read-only view of existing task state.

## Non-goals

- No interactive cockpit (arrow/select/act-on-step) — a possible later pass.
- No second simultaneous panel (sessions + task at once).
- No change to the `/task` pipeline, gates, verify, or store.
- No refresh of the inline `/task run` output vocabulary (a candidate follow-on).

## Architecture

Mirrors the session-sidebar trio (`Get-GenAITuiSessionItems` → `$State.SessionPanel.Items` →
`Format-GenAISessionSidebar` → the split branch in `Get-GenAITuiFrame`).

### New (pure / testable)

- **`Format-GenAITaskSidebar`** (pure) — parallels `Format-GenAISessionSidebar`: `-Task -Width -Height` →
  exactly `-Height` rows of `@{ Text; Color; Inverse }`, padded/truncated to width. `-Task` is the snapshot
  object or `$null`. No `-Selected`/`-Focused` (view-only). Layout: title row ` TASK`; the task name
  (ellipsis-fit); a status+progress line (`active · 2/4 done`); a separator row; then step rows; overflow →
  ` +N more`; blank-fill to height. A `$null` task renders the no-active-task hint. Colors use existing
  roles (`header-title`, `text`, `notice-dim`, `separator`) plus per-status step colors (below).
- **`Get-GenAITuiTaskSnapshot`** (IO) — reads `$script:genAITaskActive` and projects it to a single render
  object `@{ Name; Status; Done; Total; Steps = @(@{ Num; Desc; Status }) }` (`Num` = `Index + 1`; `Done` =
  count of `done`/`skipped`; `Total` = step count), or `$null` when no task is active. Analogous to
  `Get-GenAITuiSessionItems`, but a task is one object with steps (not a list), so it returns one snapshot,
  not an array — avoiding the `@($null)` one-element-array pitfall.

### Changed (thin)

- **`Get-GenAITuiFrame`** — the existing `if ($split)` branch dispatches on `$State.SidebarMode`:
  `'sessions'` → `Format-GenAISessionSidebar` (today's call, unchanged); `'task'` →
  `Format-GenAITaskSidebar -Task $State.TaskPanel.Task`. The width/`panel-bg`/separator/inverse/row-diff
  composition is untouched.
- **`Convert-GenAITuiEvent`** — recognize `Ctrl+T` → a new `ToggleTaskSidebar` event (`Ctrl+S` already
  maps to the session-panel event).
- **`Update-GenAITuiState`** — handle `ToggleTaskSidebar`: set `SidebarMode='task'` and ensure the column
  is shown; the session event sets `SidebarMode='sessions'`. Initialize new state fields `SidebarMode`
  (default `'sessions'`) and `TaskPanel = @{ Task = $null }`. **Auto-switch:** when a run begins, set
  `SidebarMode='task'` (see Data flow).
- **`Invoke-GenAITuiLoop`** — rebuild `$State.TaskPanel.Task = Get-GenAITuiTaskSnapshot` on the same
  render tick that already rebuilds session items, so the panel is live during a run.
- **`Set-GenAITask.ps1`** — (1) the `/task panel` subcommand (below); (2) the numbering fix (below).

### Reused as-is

`Get-GenAITuiContentWidth` (split decision + auto-hide < 50 cols), the column composition, `panel-bg`
tint, `Get-GenAITuiRowDiff`, and the theme color map.

## Panel content

```
 TASK
 refactor-auth
 active · 2/4 done
 ───────────────
 ✓ 1 add tests
 ▸ 2 wire config
 • 3 update docs
 • 4 verify
```

Per-step glyph + color by status (harmonizing with `Format-GenAITaskRunProgress`'s `•`/`✓`/`■`/`⏸`
vocabulary; `✓` for done is shared):

| Status  | Glyph | Role         |
|---------|-------|--------------|
| done    | `✓`   | `glyph-ok`   |
| active  | `▸`   | `heading`    |
| pending | `•`   | `text`       |
| failed  | `✗`   | `notice-warn`|
| skipped | `–`   | `notice-dim` |

Long names/descriptions ellipsis-truncate to the column width. When the step count exceeds the available
rows, the visible window **centers on the active step** (so the current step is always shown) and a
` +N more` row reports the remainder. No active task → the panel shows ` TASK` then ` (no active task)`.

## Switch & visibility behavior

- `Ctrl+T` = task view, `Ctrl+S` = sessions, in the one shared column; the last mode is remembered.
  Task mode is view-only (no selection/focus); `Ctrl+S` is the way back to the interactive session list.
- **Auto-switch on run:** when `/task run` or `/task run all` begins, `SidebarMode` flips to `'task'` so
  the run is watched live. A manual `Ctrl+S` at any time overrides it.
- **`/task panel`** — mirrors `/session panel`: toggles the sidebar column on/off and sets task mode
  (mouse-free control / parity). Registered in the `/task` dispatcher.
- Column auto-hides under 50 columns exactly as today (`Get-GenAITuiContentWidth`), regardless of mode.

## Step-numbering fix

`Set-GenAITask.ps1:89` (`/task show`) prints the raw 0-based `$s.Index`; `/task run` already displays
1-based (`Format-GenAITaskRunProgress` uses `Step $StepNumber`, and `$stopStep = $next.Index + 1`). Change
`/task show` to display `([int]$s.Index + 1)` so the panel, `/task show`, and `/task run` all agree.
**Display only** — `Step.Index` stays 0-based in storage; no data migration.

## Data flow

`$script:genAITaskActive` → `Get-GenAITuiTaskSnapshot` (rebuilt each render tick) → `$State.TaskPanel.Task`
→ `Format-GenAITaskSidebar` → `Get-GenAITuiFrame` split → `Get-GenAITuiRowDiff` → render. `/task` already
runs uncaptured/streaming in the TUI (the D fast-follow), so the loop re-renders during a run and step
statuses update live with no new refresh machinery. Auto-switch is set where the run command is
dispatched (the interactive-command path already re-renders after it returns; the mode flip lands before
the first step renders).

## Testing

Pure brain, fully unit-tested; native/render layer CI-untested per convention (verified on-box).

- `Format-GenAITaskSidebar`: title/name/status-progress/separator/step rows; the five status glyphs+colors;
  ellipsis truncation; active-centered overflow with ` +N more`; the no-active-task hint; exact `-Height`
  row count for tall and short panels.
- `Get-GenAITuiTaskSnapshot`: projection from a stubbed `$script:genAITaskActive` (name/status/done/total,
  1-based `Num`); `$null` when no active task. `InModuleScope`.
- Reducer: `Ctrl+T`→`task`, `Ctrl+S`→`sessions`, last-mode memory, and auto-switch-on-run set
  `SidebarMode='task'`; default `SidebarMode='sessions'`.
- `/task show` prints 1-based numbers; a regression assertion that `/task run`'s numbering is unchanged.
- Full Pester suite + PSScriptAnalyzer: **0 Error-severity**.

## Governance (IL5)

A read-only projection of existing in-memory task state into TUI rows. **No execution, no new gates, no
writes** — the task store, `/apply` pipeline, and verify gates are untouched. Ships to IL5 with posture
unchanged.

## Out of scope / future (sequenced follow-ons)

Interactive task cockpit (select/act on steps); refreshing the inline `/task run` output to the panel
vocabulary + step descriptions in the apply prompt; the remaining orchestrator nits (save-ordering edge,
`/task run <n>` targeting, per-task verify confirm); and the other polish themes (in-the-moment chat
control, rich markdown, discoverability).

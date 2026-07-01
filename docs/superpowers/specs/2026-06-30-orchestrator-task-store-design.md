# Orchestrator — Sub-project 1: Task model + durable store — Design

**Date:** 2026-06-30
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/orchestrator-task-store` (off `main`).

## The orchestrator (north star, for context)

PowerGenAI is growing an **in-app, persisted, resumable autonomous PowerShell dev agent**: you give it a
goal; it plans the steps; then it drives the existing pipeline — gather context → generate →
static-validate/critique → show diff → **human-approved write** → commit — step by step, and (when enabled)
checks each step by running a **human-fixed verify command**, iterating on failures, until the goal is met
or it needs a decision. It is "Claude-Code/superpowers-style agentic development, built into PowerGenAI and
bounded by the IL5 governance."

It is decomposed into a **roadmap of sub-projects**, each shippable on its own (this spec is **sub-project 1**):

1. **Task model + durable store** *(this spec — the foundation; no AI, no execution)*.
2. **Planner** — LLM decomposes the goal into an ordered step list; human approves/edits; stored on the task.
3. **Step runner (IL5-safe core)** — runs the next step: context → generate (reusing `/apply`) → validate →
   diff → gated apply → commit → mark done.
4. **Approved auto-verify** — a flagged, off-by-default, audited runner that executes the human-fixed verify
   command after a step and auto-iterates on failure (the deliberate, opt-in departure from never-execute).
5. **Autonomy + control** — run-to-completion vs step-by-step, pause/resume, progress, and how it lives in
   the synchronous TUI loop without freezing it.

### Brainstorm decisions that bind the whole roadmap

- **Archetype:** "build this for me" dev agent (goal → plan → per-step generate/validate/gated-apply/commit).
- **Verification posture:** *approved execution mode* — a new, **flagged, off-by-default, fully-audited**
  capability (sub-project 4); never silently enabled on the IL5 box without security sign-off.
- **What executes:** **only a human-fixed verify command** specified at task setup (e.g. `./build.ps1 -Task
  Test`). The AI never constructs or chooses a command; the executed command is always human-authored,
  preserving "execute human-typed input only."
- **Identity:** Tasks are **top-level and self-contained** (their own registry, parallel to Sessions).

## Problem (sub-project 1)

The orchestrator needs a durable, resumable place to hold a task: its goal, working directory, verify
command, ordered steps with per-step status, lifecycle status, and an audit trail — surviving app restarts
so a long-running task can be paused and resumed. None of this exists today: Sessions persist
conversation+settings, Checkpoints persist snapshots, but nothing models "step 3 of 7, status=in-progress."
This sub-project builds **only** that data model + its CRUD registry — no AI, no execution, no working-dir
writes. It is the foundation every later sub-project builds on.

## Goals

- A **durable, resumable Task record** persisted under `%APPDATA%\PowerGenAI\Tasks\<safe-name>\task.json`.
- Pure record/IO helpers + a `/task` dispatcher (new/list/show/switch/pause/resume/done/abandon/rm),
  mirroring the proven Sessions subsystem.
- A per-task **append-only audit log** (`task-audit.jsonl`) established from day one.
- Fully inside the IL5 boundary (pure data + registry IO; the verify command is stored, never run).

## Non-goals (deferred to later sub-projects)

- No planner / step generation (sub-project 2). `Steps` is created empty; only its **shape** is defined here.
- No step runner / generate-apply-commit loop (sub-project 3).
- No execution of the verify command or any code (sub-project 4) — it is stored as an inert string here.
- No autonomy/run-to-completion/pause-resume scheduling beyond simple status transitions (sub-project 5).
- No auto-resume of a task at startup (unlike the active session); a task becomes active only via
  `/task new` or `/task switch`.

## Architecture

A new **Tasks registry** parallel to Sessions: `%APPDATA%\PowerGenAI\Tasks\<safe-name>\task.json` (+
`task-audit.jsonl`). Pure helpers build/persist/list/apply records; a `Public/` dispatcher exposes `/task`.
The active task is held in `$script:genAITaskActive` and persisted on change. **No model calls, no
execution, no writes outside the registry.**

### Data model

**Task record** (`New-GenAITaskRecord`, pure):
```
@{
  Name          # user-chosen; -> safe dir name
  Goal          # the high-level objective (free text)
  WorkingDir    # directory the task operates in (default = active session working dir)
  VerifyCommand # human-fixed verify command string (may be '' until set); STORED, never run here
  Status        # 'new' | 'active' | 'paused' | 'done' | 'abandoned'   (created as 'new')
  Model         # AI settings to use for later sub-projects (default = active model)
  Provider
  Role
  Steps         # ordered array; EMPTY at creation (planner fills it). Step shape:
                #   @{ Index; Description; Status; Result }
                #   step Status: 'pending' | 'active' | 'done' | 'failed' | 'skipped'
  Created       # ISO 8601
  LastUsed      # ISO 8601
}
```

## Components (`Private/`, mirroring the Sessions helpers)

- **`Get-GenAITaskPath`** — registry dir `%APPDATA%\PowerGenAI\Tasks` (accepts `-Root` for tests; falls back
  to `USERPROFILE`/`TEMP` like `Get-GenAISessionPath`).
- **`ConvertTo-GenAITaskSafeName`** — task name → filesystem-safe directory name.
- **`New-GenAITaskRecord`** — pure builder (params: `-Name -Goal -WorkingDir -VerifyCommand -Model -Provider
  -Role -Now`); `Status='new'`, `Steps=@()`, `Created=LastUsed=$Now`.
- **`Save-GenAITask`** / **`Import-GenAITask`** — persist/load one record as `task.json` (JSON depth 12),
  round-tripping a populated `Steps` array.
- **`Get-GenAITaskList`** — all records, sorted **active first, then `LastUsed` desc**.
- **`Set-GenAITaskState`** — apply a record to the live `$script:genAITaskActive` (and bump `LastUsed`); pure
  where possible (IO confined to the registry).
- **`Add-GenAITaskAuditRecord`** — append-only `task-audit.jsonl` (never throws); records lifecycle events
  (created, status change, removed) with timestamp + user.

## Command shell (`Public/Set-GenAITask.ps1` — the `/task` dispatcher, mirrors `/session`)

- `/task new <name>` — prompts (via `Read-GenAIPrompt`) for goal, working dir (default = active session
  working dir), and verify command; creates + selects the task; audits `created`.
- `/task` (bare) and `/task list` — table: name, status, goal snippet, working dir, last used; active marked.
- `/task show [name]` — goal, working dir, verify command, status, and the step list with per-step status.
- `/task switch <name>` — make a task active.
- `/task pause | resume | done | abandon` — status transitions on the active task (audited).
- `/task rm <name>` — delete the task's registry dir (confirm via `Read-GenAIPrompt`); audited.

Self-registers via `Register-GenAISlashCommand` at the bottom of the file (Action type).

## Data flow

`/task new` → `Read-GenAIPrompt` (goal/dir/verify) → `New-GenAITaskRecord` → `Save-GenAITask` →
`Set-GenAITaskState` (active) → `Add-GenAITaskAuditRecord`. `/task switch` → `Import-GenAITask` →
`Set-GenAITaskState`. `/task list|show` → `Get-GenAITaskList` / `Import-GenAITask` (read-only).

## Error handling / edge cases

- Missing/unwritable registry → `Get-GenAITaskPath` falls back (USERPROFILE/TEMP); audit never throws.
- `/task switch|show|rm <name>` for an unknown task → a clear notice, no mutation.
- Duplicate name on `/task new` → reuse the safe-name slot is rejected with a notice (no silent overwrite).
- Corrupt `task.json` on import → skipped with a notice; does not crash the list.
- Empty verify command is allowed (it is only consumed in sub-project 4).

## Governance / deploy (IL5)

Pure data + registry IO. **No model calls, no execution, no working-dir writes.** The verify command is an
inert stored string. Ships to IL5. The execution capability (sub-project 4) will be separately flagged,
gated, and audited.

## Testing

- Pure helpers unit-tested with `-Root` → `TestDrive`: `New-GenAITaskRecord` field defaults; `Save`/`Import`
  round-trip including a populated `Steps` array; `ConvertTo-GenAITaskSafeName` sanitization; `Get-GenAITaskList`
  sort order (active first, then LastUsed desc); `Set-GenAITaskState` applies to `$script:genAITaskActive`;
  `Add-GenAITaskAuditRecord` appends one JSONL line and never throws on a bad path.
- `/task` dispatcher tested with mocked `Read-GenAIPrompt` (mirroring the existing session-dispatch tests):
  `new` creates+selects+audits; `switch` activates; `rm` deletes; unknown-name paths notice without mutating.
- No network/host/real-console. Full Pester suite + lint: **0 Error-severity**.

## Out of scope / future

Sub-projects 2-5 (planner, step runner, approved auto-verify, autonomy + control). The `Steps` shape and the
`VerifyCommand` field are defined here so later sub-projects extend the store without a schema migration.

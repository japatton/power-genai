# Orchestrator — Sub-project 3: The Step Runner — Design

**Date:** 2026-07-02
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/orchestrator-step-runner` (off `main`).

## Context (orchestrator roadmap)

PowerGenAI is growing an in-app, persisted, resumable autonomous PowerShell dev agent (goal → plan →
per-step generate/validate/gated-apply/commit, with opt-in human-fixed-verify-command execution). Roadmap
of 5 sub-projects, each its own spec→plan→build:

1. **Task store** — DONE & MERGED (`8a2dedc`): the durable `/task` registry; a Task carries `Goal`,
   `WorkingDir`, `VerifyCommand`, `Status`, `Model`, and `Steps` (`@{ Index; Description;
   Status(pending|active|done|failed|skipped); Result }`).
2. **Planner** — DONE & MERGED (`6addd5b`): `/task plan` decomposes the goal into ordered `Steps` (all
   `pending`); generates plan text, executes nothing.
   *(Also merged since: single-active-task semantics, `b0ddc1f`.)*
3. **Step runner** — THIS SPEC.
4. **Approved auto-verify** — flagged/off-by-default/audited runner of the human-fixed verify command.
5. **Autonomy + control** — run-to-completion vs step-by-step, pause/resume, progress.

Binding governance (whole roadmap): approved-execution-mode is flagged/off-by-default/audited (SP4); only a
human-fixed verify command ever runs; the AI never constructs a command; **writes stay human-gated**.

## Problem (sub-project 3)

The planner fills a task's `Steps` but nothing *acts* on them. The step runner takes the **next actionable
step** and drives the existing gated code-change pipeline — gather context → generate → static-validate →
diff → **human-approved write** → commit — then records the step's outcome. It **executes nothing** (same
posture as `/apply` / `/buildfeature`, which write generated code but never run it); the `VerifyCommand`
remains inert until SP4.

## Goals

- `/task run` acts on the active task's **next actionable step only**, then stops (re-invoke to advance).
- **Reuse `/apply`'s helper pipeline**, parameterized by the **task's** `WorkingDir` + `Model` (not the
  session's), since a task's working dir/model can differ from the active session's.
- Update exactly that one step's `Status`/`Result`, persist the task, and audit the outcome.
- IL5-safe: writes are human-gated; nothing is executed.

## Non-goals (deferred)

- No multi-step loop, run-to-completion, or pause/resume — one step per invocation (SP5).
- No running of the `VerifyCommand` or any generated code (SP4 owns gated execution).
- No per-step editing UI or step re-ordering (`/task run` targets the next actionable step; explicit
  step targeting like `/task run <n>` is deferred).
- No in-run regenerate-with-feedback loop — **retry = re-invoke `/task run`** (fresh generation).

## Decisions (resolved in brainstorm)

1. **Cadence:** `/task run` acts on the **next actionable step only**, then stops.
2. **"Next actionable step":** the first step by `Index` whose `Status ∉ {done, skipped}` (so `pending`,
   `failed`, and a stale `active` are all actionable). `$null` ⇒ nothing left to do.
3. **State machine on a run:** apply (`y`) ⇒ `done`; decline (`N`/other) ⇒ stays `pending` (re-run
   retries); model/transport error or PS-gate failure ⇒ `failed` (still actionable ⇒ retryable next run);
   `s` at the prompt ⇒ `skipped` (moved past).
4. **Undo = the per-step git commit**, not a session checkpoint. Task working dirs are dev repos, so the
   commit is the natural undo; `/apply`'s auto-checkpoint is session-bound and not reused here. If
   `WorkingDir` is **not** a git repo, the runner **warns before writing** (no automatic undo) and skips
   the commit offer.
5. **`active` is not persisted mid-run.** A run is synchronous and finishes before returning; a step goes
   `pending → done/failed/skipped` directly. A crash mid-run leaves it `pending` (re-run retries). The
   `active` step-status is reserved for SP5's async/progress work.
6. **Generate context:** the model sees the task **`Goal`** (overall intent) + the descriptions of
   already-`done` steps (continuity) + **this step's** `Description`, plus the repo tree and any `@file`
   references (via `Get-GenAIApplyContext`). Read-only context; no execution.

## Architecture

A new **`run`** subcommand in the existing `Set-GenAITask` dispatcher calls **`Invoke-GenAITaskStep`**
(mirrors `Invoke-GenAITaskPlan`). It selects the next actionable step, runs the reused `/apply` pipeline
against the task's `WorkingDir`/`Model`, updates the one step via a pure state helper, saves, and audits.

### New components (`Private/`, pure)

- **`Get-GenAINextTaskStep`** — param `-Task` (hashtable). Returns the first step (by `Index`) whose
  `Status ∉ {done, skipped}`, or `$null` if none. Pure; no IO.
- **`Set-GenAITaskStepStatus`** — params `-Steps` (array), `-Index` (int), `-Status` (string),
  `-Result` (optional string). Returns a **new** Steps array with only the matching step's `Status`
  (and `Result` when supplied) changed; all other entries copied unchanged. Pure; does not mutate input.

### Command action (`run` subcommand in `Public/Set-GenAITask.ps1`)

`Invoke-GenAITaskStep`:

1. Preconditions: `$script:genAITaskActive` present; `@($active.Steps).Count -gt 0` (else "run /task plan
   first"); `Test-Path $active.WorkingDir` (else the working-dir-gone notice, as `/task plan`).
2. `$step = Get-GenAINextTaskStep -Task $active`; `$null` ⇒ "all steps are done or skipped" notice; return.
3. `$model = task.Model ?? session model ?? Get-GenAIDefaultModel` (mirrors `Invoke-GenAITaskPlan`).
4. Compose `$instruction` = goal + done-step descriptions + this step's description.
5. `$ctx = Get-GenAIApplyContext -WorkingDir $active.WorkingDir -Instruction $instruction`;
   `$messages = Build-GenAIApplyMessages -Instruction $instruction -Context $ctx`.
6. Spinner around `Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens
   4000`; parse `ConvertFrom-GenAIApplyResponse`. On throw ⇒ step `failed` (save + audit `step-failed`);
   notice; return. Spinner always stopped (try/finally).
7. Advisory `Get-GenAIApplyCritique`. PS-syntax gate `Test-GenAIApplyPowerShell` per change; any parse
   error ⇒ step `failed` (save + audit `step-failed`); abort; return.
8. Per-file diff (`Get-GenAIGitDiffLine` + `Format-GenAIGitDiffLine`).
9. If not `(Test-GenAIGitRepo -RepoPath $active.WorkingDir).IsRepo` ⇒ warn "no git repo — applying has no
   automatic undo."
10. `Read-GenAIPrompt "Apply N change(s) for step <n> '<desc>'? (y apply / s skip / N stop)"`:
    - **y** ⇒ `Write-GenAIApplyChangeSet -WorkingDir $active.WorkingDir -Changes $changes`; step `done`
      with `Result` = the applied paths; `Set-GenAITaskStepStatus` → `Set-GenAITaskState -Steps` →
      reassign `$script:genAITaskActive`; `Save-GenAITask`; audit `step-applied` (step index + paths). If
      a git repo, offer commit (`y` default msg `task <name> step <n>: <desc>` / `N` / typed message) →
      `Add-GenAIGitFile` + `New-GenAIGitCommit`. Notice incl. "next: /task run".
    - **s** ⇒ step `skipped`; save; audit `step-skipped`; notice.
    - **N/other** ⇒ step stays `pending`; audit `step-declined`; notice "stopped — re-run to retry."

## Data flow

`/task run` → `Get-GenAINextTaskStep` → compose instruction → `Get-GenAIApplyContext` →
`Build-GenAIApplyMessages` → `Invoke-GenAIBuildCall` (provider choke point) →
`ConvertFrom-GenAIApplyResponse` → critique → `Test-GenAIApplyPowerShell` → diff → human gate (y/s/N) →
[`Write-GenAIApplyChangeSet` → `Set-GenAITaskStepStatus`/`Set-GenAITaskState` → `Save-GenAITask` →
`Add-GenAITaskAuditRecord` → optional `New-GenAIGitCommit`].

## Error handling / edge cases

- No active task / no steps / working dir gone ⇒ clear notice, no model call.
- No actionable step (all `done`/`skipped`) ⇒ notice, no model call.
- `Invoke-GenAIBuildCall` throws ⇒ step `failed`, audited; spinner stopped; REPL never crashes; retry next run.
- PS-syntax gate failure ⇒ step `failed`, audited, no write (whole step aborts, mirroring `/apply`).
- Decline ⇒ step unchanged (`pending`); nothing written.
- Not a git repo ⇒ warn; still allow the gated write; skip the commit offer.
- Commit declined ⇒ step remains `done` (files written); user can commit later via `/git`.
- Unexpected IO failure during the gated write or the per-step commit (after your `y`) is caught and
  audited `step-error`; the step keeps its status — a write failure leaves it `pending` (retryable), a
  commit failure after a successful write leaves it `done`. The REPL never crashes.

## Governance / deploy (IL5)

**Executes nothing.** The step description, goal, and model output are only sent-as-text, written to files
**on human confirm**, or committed to git. `VerifyCommand` remains inert (SP4). The PS-syntax gate is
static (AST parse), not execution. Same governance posture as the shipped `/apply`. Ships to IL5.

## Testing

- **`Get-GenAINextTaskStep`** (pure): returns the first `pending`/`failed`/`active` by Index; skips
  `done`/`skipped`; `$null` when all terminal; handles an empty Steps array.
- **`Set-GenAITaskStepStatus`** (pure): updates only the matching step's `Status` (+ `Result` when given),
  copies the rest unchanged, does not mutate the input array; no-op-safe on an unknown Index.
- **`run` action**: with mocked `Get-GenAIApplyContext`, `Invoke-GenAIBuildCall` (canned change-set),
  `ConvertFrom-GenAIApplyResponse`, `Test-GenAIApplyPowerShell` (ok), `Write-GenAIApplyChangeSet`,
  `Test-GenAIGitRepo`, `New-GenAIGitCommit`, and `Read-GenAIPrompt`:
  - `y` ⇒ the target step is `done`, `Result` set, task persisted (`Import-GenAITask` round-trip), audited
    `step-applied`; only that step changed.
  - `s` ⇒ target step `skipped`, persisted, audited.
  - `N` ⇒ target step stays `pending`, nothing written.
  - `Invoke-GenAIBuildCall` throws ⇒ step `failed`, persisted, audited; no write.
  - `Test-GenAIApplyPowerShell` fails ⇒ step `failed`; no write.
  - all steps `done`/`skipped` ⇒ "nothing to do" notice; model not called.
- No network/host/real-console/real-writes. Full Pester suite + lint: **0 Error-severity**.

## Out of scope / future

Sub-projects 4 (approved auto-verify) and 5 (autonomy: run-to-completion, pause/resume, progress,
persisted `active`). Explicit step targeting (`/task run <n>`), in-run regenerate-with-feedback, and a
session-style checkpoint for non-repo working dirs are future enhancements.

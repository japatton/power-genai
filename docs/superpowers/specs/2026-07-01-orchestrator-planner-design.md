# Orchestrator — Sub-project 2: The Planner — Design

**Date:** 2026-07-01
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/orchestrator-planner` (off `main`).

## Context (orchestrator roadmap)

PowerGenAI is growing an in-app, persisted, resumable autonomous PowerShell dev agent (goal → plan →
per-step generate/validate/gated-apply/commit, with opt-in human-fixed-verify-command execution). Roadmap
of 5 sub-projects, each its own spec→plan→build:

1. **Task model + durable store** — DONE & MERGED (merge `8a2dedc`): the durable `/task` registry
   (`%APPDATA%\PowerGenAI\Tasks\<safe>\task.json` + `task-audit.jsonl`); a Task carries `Goal`, `WorkingDir`,
   `VerifyCommand`, `Status`, `Steps` (`@{ Index; Description; Status; Result }`, step Status ∈
   `pending|active|done|failed|skipped`), etc. Pure data — no AI, no execution.
2. **Planner** — THIS SPEC.
3. **Step runner (IL5-safe core)** — acts on the steps (generate/validate/gated-apply/commit).
4. **Approved auto-verify** — flagged/off-by-default/audited runner of the human-fixed verify command.
5. **Autonomy + control**.

Binding governance (whole roadmap): approved-execution-mode is flagged/off-by-default/audited; only a
human-fixed verify command ever runs; the AI never constructs a command; writes stay human-gated.

## Problem (sub-project 2)

Sub-project 1 created tasks with an **empty `Steps` array** — the planner is what fills it. Given a task's
`Goal` (+ working-dir context), decompose it into an ordered list of concrete PowerShell-dev steps, let the
human shape/approve it, and store the approved steps into the task's `Steps` (each `Status='pending'`). This
generates **plan text only** — it executes nothing (same posture as `/buildfeature` generating code text).

## Goals

- `/task plan` on the active task: model-generated, human-approved, ordered step list, written to `Steps`.
- Reuse the proven `/apply` decomposition: **pure** message-builder + **pure** response-parser + a thin
  gated command action. Model calls go through the provider choke point (`Invoke-GenAIBuildCall`).
- IL5-safe: generates text, executes nothing; `VerifyCommand` still inert.

## Non-goals (deferred)

- No acting on the steps (generate/apply/commit/verify) — that is sub-project 3+.
- No per-step editing UI (approve / regenerate-with-feedback / cancel only; individual-step edit is a later
  sub-project's `/task step`).
- No advisory fast-model critique of the plan — the human is the plan reviewer (the approve gate).
- No pulling of file *contents* into the plan prompt (repo **tree** only; @-mentioned contents are a
  future enhancement).

## Decisions (resolved in brainstorm)

1. **Interaction:** show the numbered plan → **approve (`y`) / regenerate-with-feedback (`r`) / cancel (`N`)**.
   Regenerate prompts for free-text feedback and re-plans.
2. **Context:** the task's `Goal` + a **repo file-tree listing** (`Get-GenAIGitWorkingFile`, capped) of the
   task's `WorkingDir`. Read-only; no file contents.
3. **Existing steps:** `/task plan` **overwrites** the task's `Steps` after a confirm (not append).
4. **Output format:** JSON envelope `{ "steps": [ { "description": "..." } ] }` when the gateway honours
   `response_format` (probed via `Test-GenAIJsonModeSupport`, cached), else a fenced numbered-list contract
   with a heuristic parser fallback — mirroring `/buildfeature`.
5. **No plan critique** (YAGNI; the approve gate is the review).

## Architecture

`/task plan` (a new subcommand in the existing `Set-GenAITask` dispatcher) orchestrates: gather repo tree →
build messages → `Invoke-GenAIBuildCall` (buffered, with the generation spinner) → parse → gate → write
`Steps` + save + audit. The prompt-build and response-parse are extracted into pure, unit-tested helpers.

### Components (`Private/`, pure)

- **`Build-GenAITaskPlanMessages`** — params `-Goal`, `-RepoTree` (string), `-JsonMode` (bool),
  `-Feedback` (optional). Returns the messages array: a system contract asking for a **small ordered list of
  concrete, verifiable PowerShell-dev steps** (not over-fine-grained), plus a user message with the goal +
  repo tree (+ prior feedback on a regenerate). JSON-envelope contract when `-JsonMode`, else the fenced
  numbered-list contract.
- **`ConvertFrom-GenAITaskPlanResponse`** — param `-Text` (raw model output). Returns an array of trimmed
  step-description strings. Parses the JSON `steps[].description` when present; else falls back to a
  fenced/numbered-list heuristic (strip fences, take numbered/bulleted lines). Drops empty lines; tolerates
  surrounding prose. Returns `@()` on no parseable steps.

### Command action (`plan` subcommand in `Public/Set-GenAITask.ps1`)

Preconditions: an active task (`$script:genAITaskActive`) with a non-empty `Goal`; else a notice. If the
task already has `Steps`, confirm overwrite via `Read-GenAIPrompt`. Then:

1. `$tree = Get-GenAIGitWorkingFile -Path <task WorkingDir>` (capped), formatted to a listing string.
2. `$jsonMode = Test-GenAIJsonModeSupport` (cached probe).
3. **Loop:** `Build-GenAITaskPlanMessages` (+ `-Feedback` on a regenerate) → `Invoke-GenAIBuildCall`
   (spinner around it) → `ConvertFrom-GenAITaskPlanResponse`.
   - 0 steps → notice; offer regenerate or cancel.
   - else show the numbered plan and `Read-GenAIPrompt "Approve this N-step plan? (y save / r regenerate / N cancel)"`.
     - `y` → build `Steps` = each description → `@{ Index=<i>; Description; Status='pending'; Result='' }`;
       `Set-GenAITaskState -Task $active -Steps $steps -Now <now>`; reassign `$script:genAITaskActive`;
       `Save-GenAITask`; `Add-GenAITaskAuditRecord` event `planned` (step count); notice; done.
     - `r` → `Read-GenAIPrompt 'What should change?'` → set `$Feedback`; loop.
     - anything else → cancel notice; done.

## Data flow

`/task plan` → `Get-GenAIGitWorkingFile` (tree) → `Build-GenAITaskPlanMessages` →
`Invoke-GenAIBuildCall` (provider choke point) → `ConvertFrom-GenAITaskPlanResponse` → human gate →
`Set-GenAITaskState -Steps` → `Save-GenAITask` + `Add-GenAITaskAuditRecord`.

## Error handling / edge cases

- No active task / empty `Goal` → clear notice, no call.
- `Invoke-GenAIBuildCall` throws (transport/gateway) → caught; notice with the error hint; offer retry;
  never crashes the REPL. The spinner is always stopped (try/finally).
- Parser yields 0 steps → notice + regenerate/cancel (no empty `Steps` written).
- Provider without JSON mode → fence-fallback contract + heuristic parse.
- Overwrite declined → leave existing `Steps` untouched.

## Governance / deploy (IL5)

The only new capability is a **model call** via the provider choke point — allowed. **No execution**: the
plan is stored as step-description text; nothing is run; `VerifyCommand` remains inert. Ships to IL5.

## Testing

- **`Build-GenAITaskPlanMessages`** (pure): includes the goal + repo tree; emits the JSON-envelope contract
  when `-JsonMode`, the fenced contract otherwise; incorporates `-Feedback` when supplied; a system +
  user message shape.
- **`ConvertFrom-GenAITaskPlanResponse`** (pure): parses a JSON `{steps:[{description}]}` payload; parses a
  fenced numbered list; drops empty/blank entries; tolerates leading/trailing prose; returns `@()` on junk.
- **`plan` action**: with mocked `Invoke-GenAIBuildCall` (canned plan), `Read-GenAIPrompt` (approve), and
  `Get-GenAIGitWorkingFile` (a small tree) + `Test-GenAIJsonModeSupport` → asserts the active task's `Steps`
  are populated in order, all `Status='pending'`, persisted (`Import-GenAITask` round-trip), and audited;
  a `cancel` answer leaves `Steps` empty; regenerate path re-calls the model with feedback.
- No network/host/real-console. Full Pester suite + lint: **0 Error-severity**.

## Out of scope / future

Sub-projects 3-5 (step runner, approved auto-verify, autonomy). Per-step editing and @-mentioned file
contents in the plan prompt are future enhancements. The single-active-task question (multiple tasks can be
`active` today) is a decision for a later sub-project, not the planner.

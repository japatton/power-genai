# Orchestrator — Sub-project 4: Approved Auto-Verify — Design

**Date:** 2026-07-02
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/orchestrator-auto-verify` (off `main`).

## Context (orchestrator roadmap)

The in-app autonomous PowerShell dev agent: goal → plan → per-step generate/validate/gated-apply/commit,
with opt-in human-fixed-verify-command execution. Five sub-projects:

1. **Task store** — DONE (`8a2dedc`). Durable `/task` registry; a Task carries `Goal`, `WorkingDir`,
   `VerifyCommand` (stored, never run), `Status`, `Model`, `Steps`.
2. **Planner** — DONE (`6addd5b`). `/task plan` fills `Steps`.
3. **Step runner** — DONE (`c037cfc`). `/task run` acts on the next actionable step via the gated `/apply`
   pipeline (generate → PS-gate → diff → human write → commit → mark), one step per run. **Executes nothing.**
4. **Approved auto-verify** — THIS SPEC. The first capability that *runs* something.
5. **Autonomy + control** — run-to-completion, pause/resume, progress.

Binding governance (whole roadmap): approved-execution-mode is **flagged, off-by-default, fully audited**;
only a **human-fixed** verify command ever runs; the AI never constructs a command; **writes stay
human-gated**.

## Problem (sub-project 4)

Through SP3 the `VerifyCommand` is inert — stored and displayed, never run. SP4 introduces the **one**
governance-crossing capability: after a step is applied (or on demand), **run the human-fixed
`VerifyCommand`** and, on failure, **auto-iterate** — draft a fix from the failure output, gated-apply it,
re-verify — up to a hard cap. This deliberately departs from "never executes," bounded tightly: only a
human-authored command ever executes, only behind three gates, only via one documented sink.

## Goals

- Run the task's `VerifyCommand` in its `WorkingDir`, capturing output + pass/fail, only when **all three
  enablement gates** hold. Off by default; never silently enabled; every enable/run audited.
- On failure, a **capped, fully-gated** auto-iterate loop: fix instruction from the redacted failure output
  → reuse SP3's generate/validate/diff/gated-write → auto re-verify.
- Integrated into `/task run` (auto after a step apply) **and** a standalone `/task verify`.
- IL5-safe: the AI never constructs/edits the command; only `$task.VerifyCommand` is ever executed; all
  code writes remain human-gated.

## Non-goals (deferred)

- No AI-*authored* commands, ever (the executed command is always the human-fixed `VerifyCommand`).
- No unattended run-to-completion / multi-step autonomy / pause-resume (SP5). SP4 keeps SP3's one-step
  cadence; the fix loop is bounded and each apply is gated.
- No non-PowerShell verify runners, no parsing of test frameworks — pass/fail is the child process exit
  code (0 = pass).

## Decisions (resolved in brainstorm)

1. **Scope:** the verify **runner + the full capped auto-iterate loop**.
2. **Enablement = three gates** (all required): (a) `$env:POWERGENAI_ENABLE_VERIFY` truthy (box-level
   sign-off lever, off by default); (b) per-task `VerifyEnabled` bool (default `$false`); (c) a per-session
   typed `run` confirmation before the first execution. Visible "execution ENABLED" notice; fully audited.
3. **Execution = isolated child pwsh:** `pwsh -NoProfile -Command <VerifyCommand>` in the WorkingDir,
   capturing stdout+stderr and exit code, killed on timeout. Only ever the human-fixed command.
4. **Trigger:** auto after a step apply inside `/task run`, **plus** a standalone `/task verify`.
5. **Fix loop:** capped at a default of **3** rounds (`$env:POWERGENAI_VERIFY_MAX_ROUNDS` override); each
   round's apply is human-gated (`y`/`s`/`N`); auto re-verify between rounds; stop on pass, cap, or decline;
   exhaustion → step `failed` (retryable), last verify output saved to `Result`.

## Architecture

### Enablement gates — `Test-GenAIVerifyGate` (pure, `Private/`)
`Test-GenAIVerifyGate -Task <hashtable>` → `@{ Allowed=<bool>; Reason=<string> }` evaluating, in order:
env flag unset → `Reason='env'`; `-not $Task.VerifyEnabled` → `Reason='task'`; empty `VerifyCommand` →
`Reason='nocmd'`; else `Allowed=$true`. Pure over its inputs (reads `$env:POWERGENAI_ENABLE_VERIFY` only).
The **per-session confirm** (gate c) is enforced in the action, not the gate, because it prompts + mutates
session state (`$script:genAIVerifyConfirmed`).

### Execution sink — `Invoke-GenAIVerifyCommand` (`Private/`)
`Invoke-GenAIVerifyCommand -Command <str> -WorkingDir <str> [-TimeoutSec <int>]` →
`@{ Passed=<bool>; ExitCode=<int>; Output=<str>; TimedOut=<bool> }`. Spawns `pwsh -NoProfile -Command
$Command` (a child `System.Diagnostics.Process`) with the working dir set, redirecting+capturing
stdout+stderr, waiting up to `TimeoutSec` (default 300; `$env:POWERGENAI_VERIFY_TIMEOUT_SEC` override) and
killing the process tree on timeout. `Passed = ($ExitCode -eq 0) -and -not $TimedOut`. Carries the
`PSAvoidUsingInvokeExpression`/execution `SuppressMessage` + an IL5 justification comment. **Callers pass
only `$task.VerifyCommand`** — never model output. Intentionally CI-untested (real-host process spawn),
mocked everywhere above it.

### Fix instruction — `Build-GenAIVerifyFixInstruction` (pure, `Private/`)
`Build-GenAIVerifyFixInstruction -Goal -StepDescription -VerifyCommand -VerifyOutput` → an instruction
string: overall goal + the step just applied + "the verify command `<cmd>` failed with this output:" + the
(already truncated + redacted) output + "fix the code so the verify command passes." Feeds the existing
`Get-GenAIApplyContext`/`Build-GenAIApplyMessages` path (the AI drafts *code*, never a command).

### The verify + iterate action — `Invoke-GenAITaskVerify` (`Public/Set-GenAITask.ps1`)
Shared by `/task verify` and the post-apply path of `/task run`. Given the active task:
1. `$gate = Test-GenAIVerifyGate -Task $active`. If not `Allowed`, print the reason-specific notice
   (`/task verify`) or silently no-op (the `/task run` post-apply path) and return.
2. **Per-session confirm** (gate c): if `-not $script:genAIVerifyConfirmed`, prompt `type 'run' to confirm`;
   on anything else, notice + return (no execution); on `run`, set the flag + audit `verify-confirmed`.
3. `$res = Invoke-GenAIVerifyCommand -Command $active.VerifyCommand -WorkingDir $active.WorkingDir`; audit
   `verify-run` (cmd, exitCode, passed, timedOut). Show a redacted output tail + PASS/FAIL.
4. **PASS** → audit `verify-pass`; return `$true`.
5. **FAIL** → capped loop (`$max` rounds): build the fix instruction from the redacted output → run SP3's
   apply machinery (generate → critique → PS-gate → diff → `y`/`s`/`N`). On `y`: write, then re-run verify
   (audit `verify-run`); PASS → `verify-pass`, return `$true`; else next round. On `s`/`N` or cap reached →
   mark the step `failed` (via `Set-GenAITaskStepStatus`/`Set-GenAITaskState`) with the last output in
   `Result`; audit `verify-exhausted`/`verify-fail`; return `$false`.

### `/task run` integration
After SP3 marks a step applied (the `y` branch), if `Test-GenAIVerifyGate` is `Allowed`, call
`Invoke-GenAITaskVerify` before the "next: /task run" notice. PASS confirms the step; FAIL/exhaust marks it
`failed` (per above). When any gate is off, `/task run` is byte-identical to SP3.

### Task record + `/task new` + `/task verify enable|disable`
`VerifyEnabled` (bool, default `$false`) added to `New-GenAITaskRecord`, `Import-GenAITask`,
`Save-GenAITask` (round-trip), and `Set-GenAITaskState` (copy). `/task new` prompts *"Enable running the
verify command for this task? (y/N)"* **only when** a `VerifyCommand` was entered. `/task verify enable` /
`/task verify disable` toggle it on the active task (audited `verify-enabled`/`verify-disabled`).
Bare `/task verify` runs the verify+loop; `/task verify enable|disable` manage the flag.

### Startup notice
When `$env:POWERGENAI_ENABLE_VERIFY` is truthy, `Start-GenAIChat` prints a one-line
`⚠ verify execution ENABLED (per-task opt-in + confirm still required)` so the mode is never silent.

## Data flow

`/task run` (post-apply) or `/task verify` → `Test-GenAIVerifyGate` → [session confirm] →
`Invoke-GenAIVerifyCommand` (child pwsh) → redact (`Protect-GenAISensitiveText`) + audit `verify-run` →
PASS: `verify-pass` · FAIL: `Build-GenAIVerifyFixInstruction` → `Get-GenAIApplyContext`/`Build-GenAIApplyMessages`
→ `Invoke-GenAIBuildCall` → parse → critique → `Test-GenAIApplyPowerShell` → diff → human `y` →
`Write-GenAIApplyChangeSet` → re-verify … → `Set-GenAITaskStepStatus`/`Set-GenAITaskState`/`Save-GenAITask` +
audit.

## Error handling / edge cases

- Any gate off → `/task run` == SP3; `/task verify` prints which gate (`env`/`task`/`nocmd`).
- Session confirm declined → no execution; `/task run` leaves the step applied-but-unverified with a notice.
- Timeout → `Passed=$false`, `TimedOut=$true`, process killed; audit records it; treated as a failure.
- Child-pwsh spawn error → caught, reported, `Passed=$false` (not a pass); audited.
- Verify output is truncated (last ~200 lines / ~8 KB) **and** secret-redacted before display and before
  the model sees it.
- Model/gate failure in a fix round → that round fails (as in SP3); loop continues or stops per the cap.
- Exhaustion → step `failed` (retryable); applied code stays on disk/in git.

## Governance / deploy (IL5)

The **only** execution is `$task.VerifyCommand` — human-authored, never AI-constructed/edited — through the
single documented sink `Invoke-GenAIVerifyCommand`, behind three gates (env flag + per-task opt-in +
per-session confirm), off by default, with a visible notice and a full audit trail. AI output in the loop
is **code**, written only on the human `y` and never executed by us; the verify command exercises it. Ships
to IL5 with the env flag **unset** (execution stays off until security sign-off flips it). All prior golden
rules hold except the narrowly-scoped, flagged verify execution this sub-project was chartered to add.

## Testing

- **`Test-GenAIVerifyGate`** (pure): env-unset → `env`; task-off → `task`; empty command → `nocmd`; all set
  → `Allowed`. (Set/clear `$env:POWERGENAI_ENABLE_VERIFY` in the test, restore after.)
- **`Build-GenAIVerifyFixInstruction`** (pure): includes goal, step, command, and the failure output.
- **`Invoke-GenAITaskVerify` / `/task verify` / `/task run` integration** — with
  `Invoke-GenAIVerifyCommand` **mocked** (canned pass, then fail), `Read-GenAIPrompt` (confirm `run`, then
  `y`), and SP3's apply helpers mocked: PASS path audits `verify-pass` and leaves the step `done`; a FAIL →
  fix → PASS path applies a fix and re-verifies to `verify-pass`; a FAIL that exhausts the cap marks the
  step `failed` with output in `Result` and audits `verify-exhausted`; each gate-off path skips execution
  (`Invoke-GenAIVerifyCommand` invoked 0 times); a declined session confirm runs nothing.
- **`VerifyEnabled` round-trips** via `Save`/`Import-GenAITask`; `/task verify enable|disable` toggles + audits.
- `Invoke-GenAIVerifyCommand`'s real process spawn is **intentionally CI-untested** (mocked everywhere
  above). No network/host/real-console/real-command-execution in the suite. Full Pester + lint: **0 Error**.

## Out of scope / future

SP5 (run-to-completion, pause/resume, progress). Per-task max-rounds/timeout fields (env override only for
now); richer pass/fail than exit code; non-PowerShell verify runners.

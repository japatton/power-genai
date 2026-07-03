# Orchestrator — Sub-project 5: Autonomy + Control — Design

**Date:** 2026-07-03
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/orchestrator-autonomy` (off `main`).

## Context (orchestrator roadmap — the finale)

The in-app autonomous PowerShell dev agent, sub-projects 1–4, all merged/deployed:
1. **Task store** (`8a2dedc`) — durable `/task` registry.
2. **Planner** (`6addd5b`) — `/task plan` fills `Steps`.
3. **Step runner** (`c037cfc`) — `/task run` acts on the next actionable step (gated apply), one step, then stops.
4. **Approved auto-verify** (`3f4ba57`) — `/task verify` + a `/task run` post-apply hook run the human-fixed
   `VerifyCommand` behind three gates and auto-iterate a capped, gated fix loop.

SP5 is the **finale**: it adds almost no new capability — it ties the pieces into a **controllable
multi-step drive** with progress and pause/resume, inside the synchronous TUI.

Binding governance (whole roadmap): **writes stay human-gated throughout.** SP5 honors this — see Decisions.

## Problem (sub-project 5)

Today advancing a plan means re-typing `/task run` for each step. SP5 adds **run-to-completion**: auto-advance
through pending steps, **gating every apply exactly as today**, with printed progress and stop/resume control.

## Goals

- `/task run all` (and `/task run <n>`) drive multiple steps in sequence, each a full SP3/SP4 gated step.
- Stop cleanly at the first snag; the durable step store makes re-running resume.
- Printed progress + a stop/resume summary. No TUI-render-layer changes; no new freeze risk.
- **Guided autopilot:** auto-advance, auto-approve NOTHING — writes stay human-gated; verify execution stays
  behind its SP4 gates.

## Non-goals (deferred / out of scope)

- **No unattended/auto-apply mode** — the loop never auto-accepts a diff (would reopen the binding
  "writes stay human-gated" rule; explicitly declined in brainstorm).
- No TUI header progress badge (printed lines only, chosen to avoid the CI-untested render layer).
- No mid-computation interrupt / background threading — pause is a gate decision, not a signal.
- No change to `/task pause` (the higher-level task-Status concept) or to bare `/task run`'s one-step UX.

## Decisions (resolved in brainstorm)

1. **Autonomy boundary:** **guided autopilot only** — every apply (and the verify confirm) stays gated; no
   new flagged unattended mode.
2. **Command:** `/task run [all|<n>]` — bare = one step (SP3, unchanged); `all` = to completion;
   `<n>` = up to N steps.
3. **On a snag:** **stop at the first non-completion** — a `failed` step (PS-gate/model error, or verify
   exhausting its fix rounds) or a `declined` diff stops the loop with a "stopped at step i" line;
   a `skipped` step (`s`) continues; re-running `/task run all` resumes.
4. **Progress:** **printed progress lines** (a per-step header + a final tally), pure synchronous output.

## Architecture

### The one structural change: `Invoke-GenAITaskStep` returns an outcome
`Invoke-GenAITaskStep` (SP3/SP4) currently prints and returns nothing. It gains a **return value** — one of
`applied` / `skipped` / `declined` / `failed` / `none` — at each of its existing exit points, without
otherwise changing behavior (bare `/task run` ignores the return, so its UX is identical):
- generate error / no changes / PS-gate failure → `failed`.
- `y` apply, then: verify absent/off or **verify passes** → `applied`; verify **exhausts** (the SP4 hook
  returns `$false`) → `failed`. (The existing `[void](Invoke-GenAITaskVerify -Step $step)` hook becomes a
  captured `$verifyOk = Invoke-GenAITaskVerify -Step $step`.)
- `s` skip → `skipped`. `N`/other → `declined`. No actionable step at entry → `none`.

### New driver: `Invoke-GenAITaskRunAll -Max <int>` (`Public/Set-GenAITask.ps1`)
`-Max 0` = unbounded (`all`, the sentinel — only `all` passes it); `-Max n` (n ≥ 1) = up to n steps. The
dispatcher rejects a numeric arg `< 1` *before* calling the driver, so `/task run 0` can never collide with
the `-Max 0` = unbounded sentinel. Preconditions mirror `/task run` (active task; has
steps; working dir exists). Then:
```
$done = 0; $total = @($active.Steps).Count
while ($true) {
    $next = Get-GenAINextTaskStep -Task $script:genAITaskActive
    if (-not $next) { notice "all steps are done or skipped"; break }
    if ($Max -gt 0 -and $done -ge $Max) { notice "ran $Max step(s); more remain"; break }
    Write-Host (Format-GenAITaskRunProgress -StepNumber ([int]$next.Index + 1) -Total $total -Description ([string]$next.Description) -Kind 'start')
    $outcome = Invoke-GenAITaskStep
    if ($outcome -in @('applied', 'skipped')) { $done++; continue }
    # declined | failed | none → stop
    Write-Host "■ Stopped at step ... (<outcome>)"; break
}
Write-Host (Format-GenAITaskRunProgress ... -Kind 'summary')   # X done · Y failed/declined · Z remaining
```
Each iteration is the full existing gated step — `Invoke-GenAITaskStep` still does generate → critique →
PS-gate → diff → **your `y`** → write → commit offer → **SP4 verify+confirm+fix-loop**. The driver only
selects-next, prints progress, and decides continue/stop from the returned outcome.

### Pure helper: `Format-GenAITaskRunProgress` (`Private/`)
Builds the per-step header line (`• [i/total] Step <idx>: <desc>`) and the final summary
(`X done · Y stopped · Z remaining — /task run all to resume`) from counts. Pure; unit-tested.

### Dispatcher `run` arg parsing
```
'run' {
    $arg = ($rest.Trim()).ToLower()
    if ($arg -eq 'all')      { Invoke-GenAITaskRunAll -Max 0;            return }
    if ($arg -match '^\d+$')  { $n = [int]$arg; if ($n -lt 1) { notice "give a count >= 1, or 'all'"; return }; Invoke-GenAITaskRunAll -Max $n; return }
    if (-not [string]::IsNullOrWhiteSpace($arg)) { usage notice;          return }
    [void](Invoke-GenAITaskStep);                                        return   # bare = one step (SP3)
}
```

## Pause / resume

There is no unattended stretch to interrupt (the loop prompts at every gate). **Pause = `N` at the next
diff** (or `<n>` runs out, or a snag). **Resume = re-run `/task run all`** — `Get-GenAINextTaskStep` picks up
the next `pending`/`failed` step from the durable store. No new state; `/task pause` (task Status) is left
untouched as a separate higher-level concept.

## TUI / "without freezing"

`run all` is N synchronous SP3/SP4 iterations in a loop, each prompting at its gate — the TUI's normal
input/spinner handling already drives it. The only dead-air (per-step generate + the verify subprocess) is
already spinner-covered (SP3/SP4). **No TUI-render-layer / native-layer changes.**

## Error handling / edge cases

- No active task / no steps / working dir gone → the driver's preconditions notice, no loop.
- No actionable step at start → "nothing to run" (same as SP3).
- A step returns `failed` (generate/gate/verify-exhausted) or `declined` → stop with the reason; step
  statuses are already persisted by SP3/SP4, so re-running resumes.
- `Invoke-GenAITaskStep` throws unexpectedly → the driver does not swallow it beyond SP3's own `step-error`
  handling; the loop treats an unexpected non-outcome as a stop (fail-safe).
- `<n>` of `0` → the dispatcher rejects it (a count must be ≥ 1) *before* calling the driver, so it never
  collides with the `-Max 0` = unbounded sentinel that `all` uses; a huge `<n>` is harmless (the loop ends
  when no step is actionable). `^\d+$` bounds the arg to digits.

## Governance / deploy (IL5)

**No new execution and no new writes departure.** Every apply stays human-gated (SP3), verify execution stays
behind its three SP4 gates + per-session confirm; `run all` **auto-advances but auto-approves nothing**. The
driver adds no execution sink and no `VerifyCommand` handling of its own. Honors the binding "writes stay
human-gated" decision. Ships to IL5 with the verify flag still unset by default.

## Testing

- **`Format-GenAITaskRunProgress`** (pure): the per-step header and the summary strings from counts.
- **`Invoke-GenAITaskStep` outcome** (extended existing tests, `Public.TaskStep.Tests.ps1`): asserts it
  returns `applied` on a gated apply, `skipped` on `s`, `declined` on `N`, `failed` on a gate failure, and
  `failed` when the SP4 verify hook returns `$false` (mock the hook). SP3/SP4 behavior otherwise unchanged
  (existing assertions still pass).
- **`Invoke-GenAITaskRunAll`** (new, `Public.TaskRunAll.Tests.ps1`): with `Invoke-GenAITaskStep` mocked to a
  scripted sequence of outcomes and `Get-GenAINextTaskStep` reflecting the store — advances on
  `applied`/`skipped`; stops on `declined`/`failed`; respects `-Max n` (stops after n); stops with the
  "all done" notice when no step is actionable; prints the summary. No model/host/real-console.
- Full Pester suite + PSScriptAnalyzer: **0 Error-severity**.

## Out of scope / future

Unattended/auto-apply mode (a future flagged departure if ever revisited); a live TUI progress badge; per-task
run policies; parallel step execution. With SP5 the roadmap's five sub-projects are complete.

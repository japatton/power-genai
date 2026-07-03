# Orchestrator — Fast-follow Hardening (A/B/C) — Design

**Date:** 2026-07-03
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/orchestrator-hardening` (off `main`).

## Context

The 5-sub-project orchestrator roadmap is complete (merged/deployed). Its per-task and final reviews logged
a set of non-blocking fast-follows. This is a focused hardening pass covering the **CI-verifiable** ones —
Groups **A** (verify sink), **B** (verify-decline semantics), **C** (docs + test nits). The one deferred item
is **D — TUI live-streaming of `/task`** (a broad `Write-Host`→`Write-GenAIOutput` conversion whose effect is
only observable in a real TUI); it is out of scope here and will be done in a dedicated on-box session.

**Already handled (dropped from the list):** model-path traversal — `ConvertFrom-GenAIApplyResponse` rejects
rooted/`..` paths at parse time and `Write-GenAIApplyChangeSet` re-checks containment at write time, so the
diff-preview read only ever sees safe relative paths. No change needed.

Binding governance is unchanged: the only execution remains the flagged/gated human-fixed `VerifyCommand`;
AI output stays gated file writes. This pass adds **no new execution and no new gates** — it hardens
existing behavior.

## Group A — verify sink robustness (`Private/Invoke-GenAIVerifyCommand.ps1`)

Two defects flagged by the SP4 sink review:

1. **Unbounded output drain.** After `WaitForExit`, `$outTask.GetAwaiter().GetResult()` / `$errTask…` block
   **without a timeout**. On the non-timeout path, a verify command whose grandchild inherits the stdio
   handles and outlives the child keeps the pipes open, so `GetResult()` hangs the function (the timeout
   path is safe — `Kill($true)` tears down the tree). **Fix:** bound the drain —
   `[System.Threading.Tasks.Task]::WaitAll(@($outTask,$errTask), 5000)` (in a try/catch for a faulted task),
   then read `.Result` only from a task that `IsCompletedSuccessfully`; otherwise take `''`. No task's
   `.Result` is ever awaited unbounded, so the function always returns.

2. **Timeout env parse can throw / overflow.** `if ($env:POWERGENAI_VERIFY_TIMEOUT_SEC -match '^\d+$') {
   [int]$env:… }` — an all-digit value `> Int32.Max` throws on the cast (outside the try → breaks the return
   contract); and a very large value would overflow `$TimeoutSec * 1000`. **Fix:** `[int]::TryParse` +
   clamp to `[1, 86400]` (24 h; `*1000` stays inside Int32); non-numeric/overflow falls back to the 300 s
   default. `'0'`/negative → default.

Governance/behavior otherwise unchanged: still `pwsh -NoProfile -NonInteractive -Command <human VerifyCommand>`,
tree-kill on timeout, `Passed = ExitCode 0 && !TimedOut`, spawn-error → the fail-closed result.

## Group B — distinguish verify-confirm-decline from verify-failure

Today `Invoke-GenAITaskVerify` returns a **bool**; it returns `$false` on a real verify failure **and** when
the user declines the per-session typed-`run` confirm (in which case nothing ran and the step's persisted
status stays `done`). `Invoke-GenAITaskStep` maps both to outcome `failed`, so declining the confirm mid-`run
all` stops with a **"failed"** label though the step applied fine.

**Fix — a richer return + a `paused` step outcome:**

- **`Invoke-GenAITaskVerify [-Step]` returns a `[string]` result** instead of a bool:
  `pass` (verify passed) / `fail` (verify failed or exhausted) / `declined` (session confirm declined,
  nothing ran) / `blocked` (a gate is off — its own reason-notice already printed) / `noactive` (no active
  task). Standalone `/task verify` (the dispatcher call is `[void]`'d) is unaffected — it prints its own
  messages; only the returned value changes for the step-runner hook.
- **`Invoke-GenAITaskStep`'s verify hook** (`$vres = Invoke-GenAITaskVerify -Step $step`) maps:
  `pass` → keep `applied`; `fail` → `failed`; `declined` → a **new** outcome `paused`; anything else
  (`blocked`/`noactive`, not reachable through the gated hook) → keep `applied`. On `declined` the step's
  status stays `done` (it applied) — only the run-loop pauses.
- **`Invoke-GenAITaskRunAll`** continues on `applied`/`skipped` (unchanged) and **stops on `paused`** with a
  distinct summary; `paused` is a clean stop, not a failure. Re-running resumes at the next step (the
  `done` step is skipped; the session-confirm re-prompts, as designed).
- **`Format-GenAITaskRunProgress`** gains a `paused` summary arm: `⏸ Paused at step N — verify not confirmed;
  /task run all to resume.`

Bare `/task run` is unaffected (its single-step outcome is `[void]`'d). All existing gates, prompts, and
audits are untouched — this only relabels the confirm-decline path.

## Group C — docs + test nits

1. **CLAUDE.md test-conventions:** add `Invoke-GenAIVerifyCommand` to the "Intentionally untested / real-host"
   note as the deliberate **real-spawn** exception (its direct tests spawn hermetic child `pwsh`), so it
   doesn't read as a violation of "never hit the real host."
2. **Env-restore hygiene:** in `tests/Public.TaskStep.Tests.ps1`, the `'returns failed when the verify hook
   fails'` test restores `POWERGENAI_ENABLE_VERIFY` **after** its `Should` assertion, so a failing assertion
   would leak the env var into later tests. Wrap the env mutation in a `try/finally` (restore in `finally`)
   so it is always restored. (`Public.TaskVerify.Tests.ps1` already save/restores in `BeforeEach`/`AfterEach`
   — no change there.)
3. **Symmetric assertion:** the `run <n>` dispatcher-routing test also asserts `Invoke-GenAITaskStep -Times 0
   -Exactly` (matching its siblings), so a routing regression can't slip through.

## Architecture / components touched

- `Private/Invoke-GenAIVerifyCommand.ps1` — bounded drain + timeout `TryParse`/clamp (A).
- `Public/Set-GenAITask.ps1` — `Invoke-GenAITaskVerify` returns a string; `Invoke-GenAITaskStep` verify-hook
  maps to `pass`/`fail`/`paused`; `Invoke-GenAITaskRunAll` stops on `paused` (B).
- `Private/Format-GenAITaskRunProgress.ps1` — `paused` summary arm (B).
- `CLAUDE.md` (C1), `tests/Public.TaskStep.Tests.ps1` (C2 env-restore), `tests/Public.TaskDispatch.Tests.ps1` (C3).

## Governance / deploy (IL5)

No new execution, no new gates, no auto-approval. A hardens the *existing* sink (bounded drain + safe
timeout parse); B only relabels the verify-decline outcome (the step's persisted `done` state and every gate
are unchanged); C is docs/tests. Ships to IL5 with the verify flag still unset by default.

## Testing

- **A:** the existing real-spawn tests still pass (exit 0/3, output capture, timeout-kill). Add: a
  garbage/oversized `POWERGENAI_VERIFY_TIMEOUT_SEC` (e.g. `'99999999999'`) → `Invoke-GenAIVerifyCommand
  -Command 'exit 0'` returns `Passed=$true` and does **not** throw (pins the `TryParse` fix). (The
  grandchild-hang scenario is not hermetically reproducible; the bounded-drain logic is covered by the
  normal-completion tests + inspection.)
- **B:** `Invoke-GenAITaskVerify` returns `pass`/`fail`/`declined`/`blocked` on the respective paths (mock the
  sink + `Read-GenAIPrompt`); `Invoke-GenAITaskStep` returns `paused` on a verify-confirm-decline and leaves
  the step `done` (new test in `Public.TaskStep.Tests.ps1`), `applied` on verify-pass, `failed` on verify-fail
  (existing test still passes with the string return); `Invoke-GenAITaskRunAll` stops on a `paused` outcome
  (new test); `Format-GenAITaskRunProgress` emits the `paused` summary. Existing verify tests updated to the
  string return.
- **C:** the symmetric `-Times 0` assertion; env-restore hygiene keeps the suite green.
- Full Pester suite + PSScriptAnalyzer: **0 Error-severity**.

## Out of scope

**D — TUI live-streaming of `/task`** (add `/task` to `$script:genAIInteractiveCommands` + convert the
`/task` family's `Write-Host` → `Write-GenAIOutput`): deferred to an on-box session (its streaming effect is
CI-untested). Also skipped: sink stdout/stderr *interleaving* (a fidelity nit that matches the "combined"
spec) and a repeated-`Index` guard in the run-all loop (the invariant holds by construction; a human `N`
exits any degenerate loop).

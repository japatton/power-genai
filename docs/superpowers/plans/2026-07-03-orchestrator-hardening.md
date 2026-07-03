# Orchestrator Fast-follow Hardening (A/B/C) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Harden the shipped orchestrator: (A) bound the verify sink's output drain + safe timeout parse; (B) distinguish a verify-confirm-decline from a verify-failure so `/task run all` pauses cleanly instead of labeling it `failed`; (C) docs + test nits.

**Architecture:** Three small, CI-verifiable changes to already-shipped code. No new execution, no new gates, no auto-approval.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** UTF-8, BOM optional — no encoding churn.
- **No new execution / no new gates.** A hardens the existing verify sink; B only relabels the verify-decline outcome (the step's persisted `done` state and every gate/prompt/audit are unchanged); C is docs/tests. Governance posture unchanged; ships to IL5 with the verify flag unset.
- **Behavior-preserving except the intended relabel.** Bare `/task run` (single-step, outcome `[void]`'d) and standalone `/task verify` (dispatcher call `[void]`'d) are unaffected by B. Existing gates, prompts, audit events, and messages stay identical.
- `•`/`✓`/`■`/`⏸` glyphs in `Write-Host`. Subagent task commits omit the trailer.

---

## File Structure

- Modify: `Private/Invoke-GenAIVerifyCommand.ps1` (A).
- Modify: `Public/Set-GenAITask.ps1` (B: `Invoke-GenAITaskVerify` string return; `Invoke-GenAITaskStep` verify-hook mapping).
- Modify: `Private/Format-GenAITaskRunProgress.ps1` (B: `paused` summary arm).
- Modify: `tests/Private.VerifyCommand.Tests.ps1` (A), `tests/Public.TaskVerify.Tests.ps1` + `tests/Public.TaskStep.Tests.ps1` + `tests/Public.TaskRunAll.Tests.ps1` + `tests/Private.TaskRunProgress.Tests.ps1` (B), `tests/Public.TaskDispatch.Tests.ps1` (C3).
- Modify: `CLAUDE.md` (C1).

---

## Task 1 (A): Harden `Invoke-GenAIVerifyCommand` (bounded drain + safe timeout)

**Files:** Modify `Private/Invoke-GenAIVerifyCommand.ps1`. Test: `tests/Private.VerifyCommand.Tests.ps1`.

**Interfaces:** signature/return unchanged (`@{ Passed; ExitCode; Output; TimedOut }`); only the timeout parse and the output drain are made robust.

- [ ] **Step 1: Write the failing test** — add this `It` to `tests/Private.VerifyCommand.Tests.ps1` (inside the existing `Describe`):

```powershell
    It 'tolerates a garbage POWERGENAI_VERIFY_TIMEOUT_SEC (no throw; uses the default)' {
        InModuleScope PowerGenAI {
            $saved = $env:POWERGENAI_VERIFY_TIMEOUT_SEC
            try {
                $env:POWERGENAI_VERIFY_TIMEOUT_SEC = '99999999999'
                # assign directly (not inside a { } | Should -Not -Throw scriptblock, whose child scope
                # would not leak $r); a pre-fix OverflowException on this line fails the test implicitly.
                $r = Invoke-GenAIVerifyCommand -Command 'exit 0' -WorkingDir $TestDrive
                $r.Passed | Should -BeTrue
            } finally { $env:POWERGENAI_VERIFY_TIMEOUT_SEC = $saved }
        }
    }
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.VerifyCommand.Tests.ps1 -Output Detailed"`
Expected: the new test FAILS — `[int]'99999999999'` throws (`OverflowException`) in the timeout parse (which is outside the process try/catch), so `Should -Not -Throw` fails. The 4 pre-existing real-spawn tests still pass.

- [ ] **Step 3: Safe timeout parse** — in `Private/Invoke-GenAIVerifyCommand.ps1`, replace:

```powershell
    if ($TimeoutSec -le 0) {
        $TimeoutSec = if ($env:POWERGENAI_VERIFY_TIMEOUT_SEC -match '^\d+$') { [int]$env:POWERGENAI_VERIFY_TIMEOUT_SEC } else { 300 }
    }
```
with:
```powershell
    if ($TimeoutSec -le 0) {
        $envT = 0
        $TimeoutSec = if ([int]::TryParse([string]$env:POWERGENAI_VERIFY_TIMEOUT_SEC, [ref]$envT) -and $envT -ge 1) { [Math]::Min($envT, 86400) } else { 300 }
    }
```
(TryParse rejects non-numeric and `> Int32.Max` without throwing; the `86400` clamp keeps `$TimeoutSec * 1000` inside Int32; `'0'`/negative → the 300 s default.)

- [ ] **Step 4: Bounded output drain** — in the same file, replace:

```powershell
        try { $out = $outTask.GetAwaiter().GetResult() } catch { }
        try { $err = $errTask.GetAwaiter().GetResult() } catch { }
```
with:
```powershell
        try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($outTask, $errTask), 5000) } catch { }
        if ($outTask.IsCompletedSuccessfully) { $out = $outTask.Result }
        if ($errTask.IsCompletedSuccessfully) { $err = $errTask.Result }
```
(`WaitAll(tasks, 5000)` waits at most 5 s for both reads — no unbounded block if a grandchild keeps the pipes open on the non-timeout path; the try/catch swallows a faulted-task `AggregateException`; `.Result` is read only from a task that completed successfully, else `''`.)

- [ ] **Step 5: Run the tests, verify they pass**

Run the Step 2 command → 5/5 (the new test + the 4 real-spawn tests: exit 0 → Passed; exit 3 → ExitCode 3; `Write-Output` captured via the bounded drain; `Start-Sleep` + `-TimeoutSec 1` → TimedOut).

- [ ] **Step 6: Commit**

```powershell
git add Private/Invoke-GenAIVerifyCommand.ps1 tests/Private.VerifyCommand.Tests.ps1
git commit -m "fix(verify): bound the sink output drain + TryParse/clamp the timeout env"
```

---

## Task 2 (B): Distinguish verify-decline from verify-failure (+ the `paused` outcome)

**Files:** Modify `Public/Set-GenAITask.ps1` (`Invoke-GenAITaskVerify`, the `Invoke-GenAITaskStep` verify hook), `Private/Format-GenAITaskRunProgress.ps1`. Tests: `tests/Public.TaskVerify.Tests.ps1`, `tests/Public.TaskStep.Tests.ps1`, `tests/Public.TaskRunAll.Tests.ps1`, `tests/Private.TaskRunProgress.Tests.ps1`.

**Interfaces:**
- `Invoke-GenAITaskVerify [-Step]` now returns a `[string]`: `pass` / `fail` / `declined` / `blocked` / `noactive` (was a bool).
- `Invoke-GenAITaskStep`'s verify hook maps `fail` → outcome `failed`, `declined` → new outcome `paused`, else keep `applied`.
- `Invoke-GenAITaskRunAll` already stops on any non-`applied`/`skipped` outcome, so `paused` stops it (no driver change); the summary uses the new `paused` reason.
- `Format-GenAITaskRunProgress -Kind summary -StopReason paused` → the pause line.

- [ ] **Step 1: Update/expand the tests (they should fail against the current bool return)**

**(a) `tests/Public.TaskVerify.Tests.ps1`** — change the return assertions from bool to the string result:
- `'returns true and audits verify-pass when verify passes'` → `Invoke-GenAITaskVerify | Should -Be 'pass'`
- `'fixes then passes: applies a fix and re-verifies to green'` → `... | Should -Be 'pass'`
- `'exhausts the cap: marks the step failed and audits verify-exhausted'` → `... | Should -Be 'fail'`
- `'stops the loop when you decline a fix'` → `... | Should -Be 'fail'`
- `'does not run when the working dir no longer exists'` → `... | Should -Be 'blocked'`
- `'does not run when the gate is closed (task not enabled)'` → `... | Should -Be 'blocked'`
- `'does not run when the session confirm is declined'` → `... | Should -Be 'declined'`

**(b) `tests/Public.TaskStep.Tests.ps1`** — the `'returns the failed outcome when the verify hook fails'` test currently mocks `Invoke-GenAITaskVerify { $false }`; change the mock to `Mock Invoke-GenAITaskVerify { 'fail' }` (the assertion `| Should -Be 'failed'` stays), and **wrap its env mutation in try/finally** (C2 env-restore hygiene):

```powershell
    It 'returns the failed outcome when the verify hook fails' {
        InModuleScope PowerGenAI {
            $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY
            try {
                $env:POWERGENAI_ENABLE_VERIFY = '1'
                $t = $script:genAITaskActive; $t.VerifyEnabled = $true; $t.VerifyCommand = './v.ps1'; $script:genAITaskActive = $t
                Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
                Mock Invoke-GenAITaskVerify { 'fail' }
                Mock Read-GenAIPrompt { 'y' }
                (Invoke-GenAITaskStep) | Should -Be 'failed'
            } finally { $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag }
        }
    }
    It 'returns the paused outcome when the verify confirm is declined' {
        InModuleScope PowerGenAI {
            $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY
            try {
                $env:POWERGENAI_ENABLE_VERIFY = '1'
                $t = $script:genAITaskActive; $t.VerifyEnabled = $true; $t.VerifyCommand = './v.ps1'; $script:genAITaskActive = $t
                Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
                Mock Invoke-GenAITaskVerify { 'declined' }
                Mock Read-GenAIPrompt { 'y' }
                (Invoke-GenAITaskStep) | Should -Be 'paused'
            } finally { $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag }
        }
    }
```

**(c) `tests/Public.TaskRunAll.Tests.ps1`** — add a stop-on-`paused` test (mirrors the failed/declined ones):

```powershell
    It 'stops on a paused outcome' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }
            Mock Invoke-GenAITaskStep { 'paused' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 1 -Exactly
        }
    }
```

**(d) `tests/Private.TaskRunProgress.Tests.ps1`** — add a paused-summary test:

```powershell
    It 'formats the paused summary with the stop step and a resume hint' {
        InModuleScope PowerGenAI {
            $s = Format-GenAITaskRunProgress -Kind 'summary' -Done 2 -StopReason 'paused' -StopStep 3
            $s | Should -Match 'step 3'
            $s | Should -Match '/task run all'
        }
    }
```

- [ ] **Step 2: Run the affected test files, verify the new/changed ones fail**

Run:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskVerify.Tests.ps1,./tests/Public.TaskStep.Tests.ps1,./tests/Public.TaskRunAll.Tests.ps1,./tests/Private.TaskRunProgress.Tests.ps1 -Output Detailed"
```
Expected: the string-return assertions FAIL (function still returns bool; `$true`/`$false` are not `'pass'`/`'fail'`/etc.), the `paused` outcome/summary tests FAIL (no `paused` yet).

- [ ] **Step 3: `Invoke-GenAITaskVerify` returns a string** — in `Public/Set-GenAITask.ps1`, change the 7 return points (nothing else changes) and the CBH:
  - CBH `.DESCRIPTION`: change "on PASS audits verify-pass and returns `$true`" / the `$false` mentions to "returns a string result: `pass` / `fail` / `declined` (session confirm declined) / `blocked` (a gate is off) / `noactive`."
  - `if (-not $active) { … return $false }` → `… return 'noactive' }`
  - the gate-not-allowed `return $false` (after "Cannot run verify") → `return 'blocked'`
  - the working-dir-gone `return $false` → `return 'blocked'`
  - the session-confirm `if ($c -ne 'run') { … return $false }` → `… return 'declined' }`
  - the first-verify-pass `return $true` (after `verify-pass` audit) → `return 'pass'`
  - the after-fix-pass `return $true` (after `verify-pass` audit) → `return 'pass'`
  - the final `return $false` (after "Verify did not pass. The step is marked failed") → `return 'fail'`

- [ ] **Step 4: Map the outcome in the `Invoke-GenAITaskStep` verify hook** — replace:

```powershell
            if ((Test-GenAIVerifyGate -Task $script:genAITaskActive).Allowed) {
                if (-not [bool](Invoke-GenAITaskVerify -Step $step)) { $outcome = 'failed' }
            }
```
with:
```powershell
            if ((Test-GenAIVerifyGate -Task $script:genAITaskActive).Allowed) {
                switch ([string](Invoke-GenAITaskVerify -Step $step)) {
                    'fail' { $outcome = 'failed' }
                    'declined' { $outcome = 'paused' }
                }
            }
```
(`pass` and the unreachable-via-gate `blocked`/`noactive` leave `$outcome = 'applied'` — the step applied fine.)

- [ ] **Step 5: Add the `paused` summary arm** — in `Private/Format-GenAITaskRunProgress.ps1`, add a case to the `summary` switch (place it right after the `'declined'` arm):

```powershell
        'paused'   { return ('⏸ Paused at step ' + $StopStep + ' - verify not confirmed; /task run all to resume.') }
```

- [ ] **Step 6: Run the affected test files, verify they pass**

Run the Step 2 command → all pass. Also run `tests/Public.TaskDispatch.Tests.ps1` (the standalone `/task verify` dispatch is `[void]`'d — unaffected) to confirm no regression.

- [ ] **Step 7: Commit**

```powershell
git add Public/Set-GenAITask.ps1 Private/Format-GenAITaskRunProgress.ps1 tests/Public.TaskVerify.Tests.ps1 tests/Public.TaskStep.Tests.ps1 tests/Public.TaskRunAll.Tests.ps1 tests/Private.TaskRunProgress.Tests.ps1
git commit -m "feat(task): verify returns pass/fail/declined; run-all pauses (not fails) on a declined confirm"
```

---

## Task 3 (C1/C3): docs + symmetric assertion + full suite/lint

**Files:** Modify `CLAUDE.md` (C1), `tests/Public.TaskDispatch.Tests.ps1` (C3).

- [ ] **Step 1: CLAUDE.md test-conventions note (C1)** — in the `## Test conventions` section, find the line
`- Intentionally untested: \`Convert-PDFtoMD\` (Word COM), \`Invoke-LatencyTest\` (ICMP).` and append a sentence to that bullet:

```
`Invoke-GenAIVerifyCommand`'s direct tests deliberately spawn a hermetic child `pwsh` (e.g. `exit 0`) — a bounded, intentional exception to "never hit the real host", since the isolated verify sink can't be verified any other way.
```

- [ ] **Step 2: Symmetric routing assertion (C3)** — in `tests/Public.TaskDispatch.Tests.ps1`, the `'run <n> routes to the driver with -Max n'` test mocks only `Invoke-GenAITaskRunAll`. Add a `Invoke-GenAITaskStep` mock + a `-Times 0` assertion so it matches its siblings:

```powershell
    It 'run <n> routes to the driver with -Max n' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAITaskRunAll { }
            Mock Invoke-GenAITaskStep { 'none' }
            Set-GenAITask -CommandInput 'run 3'
            Should -Invoke Invoke-GenAITaskRunAll -Times 1 -Exactly -ParameterFilter { $Max -eq 3 }
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
```

- [ ] **Step 3: Full Pester suite**

Run `./build.ps1 -Task Test`. Expected: 0 failed (record the count).

- [ ] **Step 4: Lint**

Run `./build.ps1 -Task Lint`. Expected: **0 Error-severity** (pre-existing Warnings acceptable).

- [ ] **Step 5: Commit**

```powershell
git add CLAUDE.md tests/Public.TaskDispatch.Tests.ps1
git commit -m "docs+test: name the real-spawn verify-sink exception; symmetric run-<n> routing assertion"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** A bounded drain + timeout TryParse/clamp → Task 1 Steps 3-4 + the garbage-timeout test; B string return + hook `paused` mapping + formatter arm + run-all stop → Task 2 (driver needs no change — it already stops on non-continue outcomes); C1 docs → Task 3 Step 1; C2 env-restore try/finally → folded into Task 2 Step 1(b) (same test); C3 symmetric assertion → Task 3 Step 2. Path-sanitize intentionally dropped (already enforced at parse+write). D out of scope.

**Placeholder scan:** none — every code and test block is complete; every command has an expected result.

**Type consistency:** `Invoke-GenAIVerifyCommand` return shape unchanged (`@{Passed;ExitCode;Output;TimedOut}`); `Invoke-GenAITaskVerify` now `[string]` ∈ `pass|fail|declined|blocked|noactive`; the hook `switch`es the string; `Invoke-GenAITaskStep` outcome gains `paused` (a stop outcome the driver already handles); `Format-GenAITaskRunProgress -StopReason paused` → string. Standalone `/task verify` + bare `/task run` both `[void]` the return, so the string change can't leak to the host. `Task.WaitAll(Task[], int)` + `IsCompletedSuccessfully`/`Result` are .NET (PS 7.6) APIs.

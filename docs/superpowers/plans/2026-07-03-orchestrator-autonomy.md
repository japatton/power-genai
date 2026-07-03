# Autonomy + Control (Orchestrator SP5) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `/task run [all|<n>]` — auto-advance through pending steps (guided autopilot: every apply stays human-gated), stopping at the first snag, with printed progress and re-run-to-resume.

**Architecture:** `Invoke-GenAITaskStep` gains a return **outcome** (`applied`/`skipped`/`declined`/`failed`/`none`) and a `-Quiet` switch. A new `Invoke-GenAITaskRunAll -Max <int>` driver loops over it (continue on `applied`/`skipped`, stop otherwise), printing progress via a pure `Format-GenAITaskRunProgress` helper. No new execution, no auto-approval, no TUI-render-layer changes.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** UTF-8, BOM optional — no encoding churn.
- **Guided autopilot — writes stay human-gated.** `run all` auto-ADVANCES but auto-APPROVES nothing: every apply is still your `y`, and verify execution stays behind its three SP4 gates + per-session confirm. **No new execution sink, no auto-apply, no `VerifyCommand` handling in the driver.** Honors the binding "writes stay human-gated" decision.
- **`Invoke-GenAITaskStep`'s only pipeline output must be the outcome string.** `[void]` the one internal call that can emit (`Add-GenAIGitFile`); bare `/task run` and the driver capture/void the return so it never leaks to the host. The outcome unit tests (`| Should -Be 'applied'`) will fail if anything leaks.
- **Behavior-preserving refactor.** Bare `/task run`'s UX is unchanged; `-Quiet` only suppresses chrome that is redundant inside the loop (the pre-diff "Step N of M" header and the "Next: /task run" hints). All existing SP3/SP4 `Public.TaskStep.Tests.ps1` / `Public.TaskDispatch.Tests.ps1` assertions still pass.
- **Model id** via the existing `task.Model ?? $script:genAIActiveModel ?? (Get-GenAIDefaultModel)`. `•`/`✓`/`■` glyphs in `Write-Host`. Subagent task commits omit the trailer.

---

## File Structure

- Modify: `Public/Set-GenAITask.ps1` — refactor `Invoke-GenAITaskStep` (return outcome + `-Quiet`); add `Invoke-GenAITaskRunAll`; rework the `run` dispatcher case; help/CBH.
- Create: `Private/Format-GenAITaskRunProgress.ps1` (pure).
- Test: extend `tests/Public.TaskStep.Tests.ps1`; create `tests/Private.TaskRunProgress.Tests.ps1`, `tests/Public.TaskRunAll.Tests.ps1`.
- Modify: `CLAUDE.md`.

---

## Task 1: `Invoke-GenAITaskStep` returns an outcome + `-Quiet`

**Files:** Modify `Public/Set-GenAITask.ps1` (the `Invoke-GenAITaskStep` function). Test: `tests/Public.TaskStep.Tests.ps1`.

**Interfaces:**
- Produces: `Invoke-GenAITaskStep [-Quiet]` → a `[string]` outcome, one of `applied` / `skipped` / `declined` / `failed` / `none`. `-Quiet` suppresses the pre-diff step header and the "Next: /task run" hints (for use inside the driver). Otherwise identical behavior to today.

- [ ] **Step 1: Write the failing tests** — add these `It` blocks to `tests/Public.TaskStep.Tests.ps1` (inside the existing `Describe`, which already has the pipeline mocks + a task with a pending step in `BeforeEach`):

```powershell
    It 'returns the applied outcome on a gated apply' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAITaskStep) | Should -Be 'applied'
        }
    }
    It 'returns the skipped outcome on s' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 's' }
            (Invoke-GenAITaskStep) | Should -Be 'skipped'
        }
    }
    It 'returns the declined outcome on N' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            (Invoke-GenAITaskStep) | Should -Be 'declined'
        }
    }
    It 'returns the failed outcome on a PS-gate failure' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIApplyPowerShell { @{ Ok = $false; Errors = @('parse error') } }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAITaskStep) | Should -Be 'failed'
        }
    }
    It 'returns the failed outcome when the verify hook fails' {
        InModuleScope PowerGenAI {
            $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            $t = $script:genAITaskActive; $t.VerifyEnabled = $true; $t.VerifyCommand = './v.ps1'; $script:genAITaskActive = $t
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            Mock Invoke-GenAITaskVerify { $false }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAITaskStep) | Should -Be 'failed'
            $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag
        }
    }
    It 'returns the none outcome when no step is actionable' {
        InModuleScope PowerGenAI {
            $t = $script:genAITaskActive
            $t.Steps = @(@{ Index = 0; Description = 'a'; Status = 'done'; Result = '' })
            $script:genAITaskActive = $t
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAITaskStep) | Should -Be 'none'
        }
    }
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskStep.Tests.ps1 -Output Detailed"`
Expected: the new outcome tests FAIL (today `Invoke-GenAITaskStep` returns `$null`, so `Should -Be 'applied'` etc. fail). The pre-existing tests still pass.

- [ ] **Step 3: Refactor `Invoke-GenAITaskStep`**

Replace the entire `Invoke-GenAITaskStep` function in `Public/Set-GenAITask.ps1` with this (changes vs. today: `[switch]$Quiet` param; every `return` now returns an outcome string; the pre-diff header + the "Next" hints are gated on `-not $Quiet`; the verify hook result is captured into the outcome; `Add-GenAIGitFile` is `[void]`'d; CBH notes the return + `-Quiet`). **Nothing else changes** — all gates, prompts, audits, and messages are identical.

```powershell
function Invoke-GenAITaskStep {
    <#
    .SYNOPSIS
        Runs the active task's next actionable step through the gated /apply pipeline; returns an outcome.
    .DESCRIPTION
        Selects the first step whose Status is not done/skipped, composes an instruction from the task Goal +
        already-done steps + this step, asks the model (via Invoke-GenAIBuildCall) for a change-set against
        the task's WorkingDir, shows an advisory critique + a PS-syntax gate + a per-file diff, and on your
        confirm writes the files and marks the step done (y) / skipped (s) / leaves it pending (N). Then, ONLY
        when the approved-execution gates all hold, runs the human-fixed VerifyCommand via Invoke-GenAITaskVerify;
        otherwise nothing is run. AI/model output is only ever written as gated files - never executed.
        RETURNS a [string] outcome: 'applied' / 'skipped' / 'declined' / 'failed' / 'none' (for the run driver).
    .PARAMETER Quiet
        Suppresses the pre-diff step header and the "Next: /task run" hints (used by /task run all).
    .EXAMPLE
        Invoke-GenAITaskStep
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Writes are human-gated; the only thing ever executed is the
        human-fixed VerifyCommand (behind the approved-execution gates), never AI/model output.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user task record + human-gated file changes; the only execution is the flagged/gated human-fixed VerifyCommand (never AI/model output).')]
    [CmdletBinding()]
    param([switch]$Quiet)
    $active = $script:genAITaskActive
    if (-not $active) { Write-Host "`n• No active task. /task new <name> or /task switch <name> first.`n" -ForegroundColor Yellow; return 'none' }
    if (@($active.Steps).Count -eq 0) { Write-Host "`n• The active task has no steps yet. Run /task plan first.`n" -ForegroundColor Yellow; return 'none' }
    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-Host ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -ForegroundColor Yellow
        return 'none'
    }
    $step = Get-GenAINextTaskStep -Task $active
    if (-not $step) { Write-Host "`n• All steps are done or skipped - nothing to run.`n" -ForegroundColor Cyan; return 'none' }

    $stepIdx = [int]$step.Index
    $stepNum = $stepIdx + 1
    $total = @($active.Steps).Count
    $model = if ([string]$active.Model) { [string]$active.Model } elseif ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    $work = [string]$active.WorkingDir

    $done = @($active.Steps | Where-Object { [string]$_.Status -eq 'done' } | Sort-Object { [int]$_.Index })
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('Overall task goal: ' + [string]$active.Goal)
    if ($done.Count -gt 0) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('Already completed steps:')
        foreach ($d in $done) { [void]$sb.AppendLine('- ' + [string]$d.Description) }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Implement THIS step now: ' + [string]$step.Description)
    $instruction = $sb.ToString()

    $spinner = $null; $spinRow = 0
    if ($script:genAITuiState) { $spinRow = [int]$script:genAITuiState.Height - 1; $spinner = Start-GenAISpinner -Row $spinRow -Col 3 }
    $changes = $null
    try {
        $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction $instruction
        $messages = Build-GenAIApplyMessages -Instruction $instruction -Context $ctx
        $resp = Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 4000
        $changes = @(ConvertFrom-GenAIApplyResponse -Text ([string]$resp))
    } catch {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'failed' -AuditEvent 'step-failed' -AuditExtra @{ error = $_.Exception.Message }
        Write-Host ("`n• Step " + $stepNum + " generation failed: " + $_.Exception.Message + "  (marked failed; /task run to retry)`n") -ForegroundColor Red
        return 'failed'
    }
    if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }

    if ($changes.Count -eq 0) {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'failed' -AuditEvent 'step-failed' -AuditExtra @{ error = 'no changes produced' }
        Write-Host ("`n• Step " + $stepNum + ": the model produced no file changes (marked failed; /task run to retry).`n") -ForegroundColor Yellow
        return 'failed'
    }

    $crit = Get-GenAIApplyCritique -Changes $changes
    if ($crit) { Write-Host "`nCritique:" -ForegroundColor Cyan; Write-Host $crit -ForegroundColor Gray }

    $gateFail = [System.Collections.Generic.List[string]]::new()
    foreach ($c in $changes) {
        $g = Test-GenAIApplyPowerShell -Path $c.Path -Content $c.Content
        if (-not $g.Ok) { $gateFail.Add("$($c.Path): $(@($g.Errors) -join '; ')") }
    }
    if ($gateFail.Count -gt 0) {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'failed' -AuditEvent 'step-failed' -AuditExtra @{ error = 'ps-syntax-gate' }
        Write-Host "`n• Aborted - PowerShell syntax errors (step marked failed; /task run to retry):" -ForegroundColor Red
        foreach ($e in $gateFail) { Write-Host ('  ' + $e) -ForegroundColor Red }
        return 'failed'
    }

    if (-not $Quiet) { Write-Host ("`nStep " + $stepNum + ' of ' + $total + ': ' + [string]$step.Description) -ForegroundColor Cyan }
    foreach ($c in $changes) {
        $abs = Join-Path $work ($c.Path -replace '/', '\')
        $oldLines = if (Test-Path -LiteralPath $abs) { ([System.IO.File]::ReadAllText($abs) -replace "`r`n", "`n") -split "`n" } else { @() }
        $newLines = if ([string]::IsNullOrEmpty([string]$c.Content)) { @() } else { ([string]$c.Content -replace "`r`n", "`n") -split "`n" }
        Write-Host ("`n--- " + $c.Path) -ForegroundColor Cyan
        foreach ($ln in (Format-GenAIGitDiffLine -DiffText ((Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"))) {
            Write-Host $ln.Text -ForegroundColor $ln.Color
        }
    }

    $isRepo = (Test-GenAIGitRepo -RepoPath $work).IsRepo
    if (-not $isRepo) { Write-Host "`n• Note: the working dir is not a git repo - applying has no automatic undo." -ForegroundColor DarkYellow }

    $ans = (Read-GenAIPrompt -Prompt ('Apply ' + $changes.Count + ' file change(s) for step ' + $stepNum + '? (y apply / s skip / N stop)')).Trim().ToLower()
    if ($ans -in @('y', 'yes')) {
        $outcome = 'applied'
        try {
            $written = @(Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes)
            Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'done' -Result ('applied: ' + (@($written) -join ', ')) -AuditEvent 'step-applied' -AuditExtra @{ paths = @($written) }
            Write-Host ("`n• Applied step " + $stepNum + ' (' + $written.Count + ' file(s)).') -ForegroundColor Green
            if ($isRepo) {
                $c2 = (Read-GenAIPrompt -Prompt 'Commit now? (y / N / type a message)').Trim()
                if ($c2 -notmatch '^(n|no|)$') {
                    $msg = if ($c2 -match '^(y|yes)$') { 'task ' + [string]$active.Name + ' step ' + $stepNum + ': ' + [string]$step.Description } else { $c2 }
                    $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
                    [void](Add-GenAIGitFile -RepoPath $work -Path $written)
                    $id = New-GenAIGitCommit -RepoPath $work -Message $msg -Name $name -Email "$name@localhost"
                    Write-Host ("`n• Committed " + $id.Substring(0, 7) + ': ' + $msg) -ForegroundColor Green
                }
            }
            if ((Test-GenAIVerifyGate -Task $script:genAITaskActive).Allowed) {
                if (-not [bool](Invoke-GenAITaskVerify -Step $step)) { $outcome = 'failed' }
            }
            if (-not $Quiet) { Write-Host "`n• Next: /task run  (or /task show to review).`n" -ForegroundColor DarkGray }
        } catch {
            Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'step-error'; user = $env:USERNAME; step = $stepIdx; error = $_.Exception.Message }
            Write-Host ("`n• Step " + $stepNum + " errored during apply/commit: " + $_.Exception.Message + "  (/task show to review; /task run to retry)`n") -ForegroundColor Red
            $outcome = 'failed'
        }
        return $outcome
    } elseif ($ans -eq 's') {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'skipped' -AuditEvent 'step-skipped'
        Write-Host ("`n• Skipped step " + $stepNum + "." + $(if (-not $Quiet) { ' Next: /task run.' } else { '' }) + "`n") -ForegroundColor Yellow
        return 'skipped'
    } else {
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'step-declined'; user = $env:USERNAME; step = $stepIdx }
        Write-Host ("`n• Stopped; step " + $stepNum + " left pending. /task run to retry.`n") -ForegroundColor DarkGray
        return 'declined'
    }
}
```

- [ ] **Step 4: Void the return in the bare `run` dispatcher case (prevent the outcome leaking to the host)**

In `Set-GenAITask`, the current `'run'` case is `'run' { Invoke-GenAITaskStep; return }`. Since the function now returns a string, change the bare invocation to void it (Task 3 rebuilds this case fully; this interim change keeps the suite green after Task 1):
```powershell
        'run' { [void](Invoke-GenAITaskStep); return }
```

- [ ] **Step 5: Run the tests, verify they pass**

Run the Step 2 command → the new outcome tests PASS and every pre-existing `Public.TaskStep.Tests.ps1` test still passes. Also run `tests/Public.TaskDispatch.Tests.ps1` (no regression).

- [ ] **Step 6: Commit**

```powershell
git add Public/Set-GenAITask.ps1 tests/Public.TaskStep.Tests.ps1
git commit -m "refactor(task): Invoke-GenAITaskStep returns an outcome + -Quiet (for run-all)"
```

---

## Task 2: `Format-GenAITaskRunProgress` (pure progress/summary formatter)

**Files:** Create `Private/Format-GenAITaskRunProgress.ps1`. Test: `tests/Private.TaskRunProgress.Tests.ps1`.

**Interfaces:** `Format-GenAITaskRunProgress -Kind <'step'|'summary'> [-StepNumber -Total -Description] [-Done -StopReason -StopStep]` → a `[string]` line. Pure.

- [ ] **Step 1: Write the failing test** — create `tests/Private.TaskRunProgress.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAITaskRunProgress' {
    It 'formats a step header with position and description' {
        InModuleScope PowerGenAI {
            $s = Format-GenAITaskRunProgress -Kind 'step' -StepNumber 3 -Total 7 -Description 'update the manifest'
            $s | Should -Match '\[3/7\]'
            $s | Should -Match 'update the manifest'
        }
    }
    It 'formats the complete summary' {
        InModuleScope PowerGenAI {
            Format-GenAITaskRunProgress -Kind 'summary' -Done 7 -StopReason 'complete' | Should -Match 'complete'
        }
    }
    It 'formats the failed summary with the stop step and a resume hint' {
        InModuleScope PowerGenAI {
            $s = Format-GenAITaskRunProgress -Kind 'summary' -Done 2 -StopReason 'failed' -StopStep 3
            $s | Should -Match 'step 3'
            $s | Should -Match '/task run all'
        }
    }
    It 'formats the max summary with a resume hint' {
        InModuleScope PowerGenAI {
            Format-GenAITaskRunProgress -Kind 'summary' -Done 2 -StopReason 'max' | Should -Match '/task run all'
        }
    }
    It 'formats the declined summary' {
        InModuleScope PowerGenAI {
            Format-GenAITaskRunProgress -Kind 'summary' -Done 1 -StopReason 'declined' -StopStep 2 | Should -Match 'declined'
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails** — `CommandNotFoundException`.

- [ ] **Step 3: Implement** — create `Private/Format-GenAITaskRunProgress.ps1`:

```powershell
function Format-GenAITaskRunProgress {
    <#
    .SYNOPSIS
        Builds the /task run all per-step header and the run summary line (pure).
    .DESCRIPTION
        Pure string builder. Kind 'step' -> "• [n/total] Step n: <desc>". Kind 'summary' -> a line keyed by
        StopReason (complete / max / failed / declined / none), with a "/task run all to resume" hint when
        steps remain. No IO, no state.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('step', 'summary')][string]$Kind,
        [int]$StepNumber, [int]$Total, [string]$Description,
        [int]$Done, [string]$StopReason, [int]$StopStep
    )
    if ($Kind -eq 'step') {
        return ('• [' + $StepNumber + '/' + $Total + '] Step ' + $StepNumber + ': ' + $Description)
    }
    switch ($StopReason) {
        'complete' { return ('✓ Done - all steps complete or skipped (' + $Done + ' this run).') }
        'max'      { return ('■ Ran ' + $Done + ' step(s); more remain - /task run all to resume.') }
        'failed'   { return ('■ Stopped at step ' + $StopStep + ' (failed) - review, then /task run all to resume.') }
        'declined' { return ('■ Stopped at step ' + $StopStep + ' (declined) - /task run all to resume.') }
        'none'     { return ('■ Stopped - nothing actionable (' + $Done + ' done this run).') }
        default    { return ('■ Stopped (' + $Done + ' done this run) - /task run all to resume.') }
    }
}
```

- [ ] **Step 4: Run it, verify it passes** (5/5).

- [ ] **Step 5: Commit**

```powershell
git add Private/Format-GenAITaskRunProgress.ps1 tests/Private.TaskRunProgress.Tests.ps1
git commit -m "feat(task): Format-GenAITaskRunProgress - pure run-all progress/summary lines"
```

---

## Task 3: `Invoke-GenAITaskRunAll` driver + `run [all|<n>]` dispatcher

**Files:** Modify `Public/Set-GenAITask.ps1`. Test: `tests/Public.TaskRunAll.Tests.ps1`.

**Interfaces:** `Invoke-GenAITaskRunAll -Max <int>` (`-Max 0` = unbounded/`all`, only passed by `all`; `-Max n` for `n ≥ 1`). Loops `Get-GenAINextTaskStep` → progress → `Invoke-GenAITaskStep -Quiet`; continues on `applied`/`skipped`, stops otherwise; prints the summary.

- [ ] **Step 1: Write the failing tests** — create `tests/Public.TaskRunAll.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAITaskRunAll' {
    BeforeEach {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $rec = New-GenAITaskRecord -Name 'r1' -Goal 'g' -WorkingDir $TestDrive -Now '2026-07-03T00:00:00'
            $rec.Status = 'active'
            $rec.Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'pending'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'pending'; Result = '' }
                @{ Index = 2; Description = 'c'; Status = 'pending'; Result = '' }
            )
            $script:genAITaskActive = $rec
        }
    }
    It 'advances through every step then stops (complete)' {
        InModuleScope PowerGenAI {
            $script:nq = [System.Collections.Queue]::new()
            $script:nq.Enqueue($script:genAITaskActive.Steps[0]); $script:nq.Enqueue($script:genAITaskActive.Steps[1]); $script:nq.Enqueue($script:genAITaskActive.Steps[2]); $script:nq.Enqueue($null)
            Mock Get-GenAINextTaskStep { if ($script:nq.Count) { $script:nq.Dequeue() } else { $null } }
            Mock Invoke-GenAITaskStep { 'applied' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 3 -Exactly
        }
    }
    It 'stops at the first failed step' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }
            Mock Invoke-GenAITaskStep { 'failed' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 1 -Exactly
        }
    }
    It 'stops when you decline' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }
            Mock Invoke-GenAITaskStep { 'declined' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 1 -Exactly
        }
    }
    It 'continues past a skip' {
        InModuleScope PowerGenAI {
            $script:nq = [System.Collections.Queue]::new()
            $script:nq.Enqueue($script:genAITaskActive.Steps[0]); $script:nq.Enqueue($script:genAITaskActive.Steps[1]); $script:nq.Enqueue($null)
            Mock Get-GenAINextTaskStep { if ($script:nq.Count) { $script:nq.Dequeue() } else { $null } }
            Mock Invoke-GenAITaskStep { 'skipped' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 2 -Exactly
        }
    }
    It 'respects -Max (does at most N steps)' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }   # always actionable
            Mock Invoke-GenAITaskStep { 'applied' }
            Invoke-GenAITaskRunAll -Max 2
            Should -Invoke Invoke-GenAITaskStep -Times 2 -Exactly
        }
    }
    It 'does nothing when there are no steps' {
        InModuleScope PowerGenAI {
            $t = $script:genAITaskActive; $t.Steps = @(); $script:genAITaskActive = $t
            Mock Invoke-GenAITaskStep { 'applied' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails** — `Invoke-GenAITaskRunAll` not defined.

- [ ] **Step 3: Add `Invoke-GenAITaskRunAll`** to `Public/Set-GenAITask.ps1` (after `Invoke-GenAITaskVerify`, before the `Register-GenAISlashCommand` call):

```powershell
function Invoke-GenAITaskRunAll {
    <#
    .SYNOPSIS
        Drives the active task's steps to completion (or up to -Max), gating every apply (the /task run all action).
    .DESCRIPTION
        Guided autopilot: loops the existing per-step runner (Invoke-GenAITaskStep -Quiet), advancing on an
        'applied'/'skipped' outcome and STOPPING on 'declined'/'failed'/'none'. -Max 0 = all pending steps;
        -Max n = up to n. Prints per-step progress + a summary. Auto-APPROVES nothing - every apply is still
        your y and verify stays behind its gates; the durable step store means re-running resumes.
    .PARAMETER Max
        0 = run all pending steps; n >= 1 = run up to n steps then stop.
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. No new execution; drives the gated step runner.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Drives the human-gated step runner; auto-approves nothing and adds no execution of its own.')]
    [CmdletBinding()]
    param([int]$Max = 0)
    $active = $script:genAITaskActive
    if (-not $active) { Write-Host "`n• No active task. /task new <name> or /task switch <name> first.`n" -ForegroundColor Yellow; return }
    if (@($active.Steps).Count -eq 0) { Write-Host "`n• The active task has no steps yet. Run /task plan first.`n" -ForegroundColor Yellow; return }
    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-Host ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -ForegroundColor Yellow
        return
    }
    $total = @($active.Steps).Count
    $done = 0; $stopReason = 'complete'; $stopStep = 0
    while ($true) {
        $next = Get-GenAINextTaskStep -Task $script:genAITaskActive
        if (-not $next) { $stopReason = 'complete'; break }
        if ($Max -gt 0 -and $done -ge $Max) { $stopReason = 'max'; break }
        $stopStep = [int]$next.Index + 1
        Write-Host ("`n" + (Format-GenAITaskRunProgress -Kind 'step' -StepNumber $stopStep -Total $total -Description ([string]$next.Description))) -ForegroundColor Cyan
        $outcome = [string](Invoke-GenAITaskStep -Quiet)
        if ($outcome -in @('applied', 'skipped')) { $done++; continue }
        $stopReason = $outcome
        break
    }
    $color = if ($stopReason -eq 'complete') { 'Green' } else { 'Yellow' }
    Write-Host ("`n" + (Format-GenAITaskRunProgress -Kind 'summary' -Done $done -StopReason $stopReason -StopStep $stopStep) + "`n") -ForegroundColor $color
}
```

- [ ] **Step 4: Rework the `run` dispatcher case** in `Set-GenAITask`. Replace `'run' { [void](Invoke-GenAITaskStep); return }` (from Task 1) with:

```powershell
        'run' {
            $rarg = ($rest.Trim()).ToLower()
            if ($rarg -eq 'all') { Invoke-GenAITaskRunAll -Max 0; return }
            if ($rarg -match '^\d+$') {
                $rn = [int]$rarg
                if ($rn -lt 1) { Write-Host "`n• Give a step count >= 1, or 'all'.`n" -ForegroundColor Yellow; return }
                Invoke-GenAITaskRunAll -Max $rn; return
            }
            if (-not [string]::IsNullOrWhiteSpace($rarg)) { Write-Host ("`n• Unknown /task run argument '" + $rarg + "'. Usage: /task run [all|<n>].`n") -ForegroundColor Yellow; return }
            [void](Invoke-GenAITaskStep); return
        }
```

- [ ] **Step 5: Surface `run [all|<n>]` in the CBH** — in `Set-GenAITask`'s `.DESCRIPTION`, change the `run` mention so it reads `run [all|<n>]` (e.g. `plan, run [all|<n>], verify, ...`). No other subcommand-list edits are required (`run` already appears in the list footer / `-Description`).

- [ ] **Step 6: Run the tests + a governance grep**

Run `tests/Public.TaskRunAll.Tests.ps1` (7/7), `tests/Public.TaskStep.Tests.ps1`, and `tests/Public.TaskDispatch.Tests.ps1` (no regressions).
Governance grep:
```powershell
pwsh -NoProfile -Command "Select-String -Path ./Public/Set-GenAITask.ps1,./Private/Format-GenAITaskRunProgress.ps1 -Pattern 'Invoke-Expression','\biex\b','Invoke-Command','\.Invoke\(','Start-Process'"
```
Expected: `Invoke-GenAITaskRunAll` and `Format-GenAITaskRunProgress` add NO execution sink; the only pre-existing `Invoke-GenAIVerifyCommand` sites are unchanged. The driver auto-approves nothing (`Invoke-GenAITaskStep -Quiet` still gates every apply).

- [ ] **Step 7: Commit**

```powershell
git add Public/Set-GenAITask.ps1 tests/Public.TaskRunAll.Tests.ps1
git commit -m "feat(task): /task run [all|<n>] - guided-autopilot run-to-completion driver"
```

---

## Task 4: CLAUDE.md note + full suite + lint

**Files:** Modify `CLAUDE.md`.

- [ ] **Step 1: Add the run-all sentence to the Tasks bullet** — in `CLAUDE.md`, after the `/task run` sentence (the sub-project-3 one), append:

```
`/task run all` (or `/task run <n>`) is **guided autopilot** (sub-project 5): it auto-advances through pending steps — gating **every** apply and the verify confirm exactly as one-step `/task run` does — printing per-step progress, and **stops at the first snag** (a failed step or a declined diff); re-running resumes from the durable step store. It auto-advances but **auto-approves nothing** (writes stay human-gated), and adds no new execution.
```

- [ ] **Step 2: Full Pester suite**

Run `./build.ps1 -Task Test`. Expected: 0 failed (record the count).

- [ ] **Step 3: Lint**

Run `./build.ps1 -Task Lint`. Expected: **0 Error-severity** (pre-existing Warnings acceptable).

- [ ] **Step 4: Commit**

```powershell
git add CLAUDE.md
git commit -m "docs: note /task run all (guided autopilot, sub-project 5) in CLAUDE.md"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** outcome-return refactor → Task 1; `-Quiet` chrome suppression → Task 1; command `/task run [all|<n>]` → Task 3 dispatcher (with the `<1` guard so `run 0` never hits the `-Max 0`=all sentinel); stop-at-first-snag → Task 3 driver (`applied`/`skipped` continue, else break); printed progress → Task 2 formatter + Task 3 driver; pause=decline / resume=re-run → inherent (durable store + break); guided-autopilot governance (no auto-approve, no new execution) → Task 1 keeps every gate, Task 3 grep; docs → Task 4.

**Placeholder scan:** none — every code and test block is complete; every command has an expected result.

**Type consistency:** `Invoke-GenAITaskStep [-Quiet]` → `[string]` outcome ∈ `applied|skipped|declined|failed|none`; `Format-GenAITaskRunProgress -Kind step|summary …` → `[string]`; `Invoke-GenAITaskRunAll -Max [int]` → void; driver consumes the outcome via `-in @('applied','skipped')`. The refactor `[void]`s `Add-GenAIGitFile` and captures `Invoke-GenAITaskVerify` so the outcome is the sole pipeline output (asserted by the Task 1 `| Should -Be` tests). Reused SP3/SP4 helper signatures unchanged.

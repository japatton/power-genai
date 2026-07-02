# Step Runner (Orchestrator SP3) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `/task run` — act on the active task's next actionable step via the reused `/apply` gated pipeline (generate → validate → diff → human-approved write → commit), update that one step's status, then stop. Executes nothing.

**Architecture:** A `run` subcommand in the existing `Set-GenAITask` dispatcher calls a new `Invoke-GenAITaskStep` action that reuses `/apply`'s helper pipeline parameterized by the task's `WorkingDir`/`Model`, plus two pure `Private/` helpers (`Get-GenAINextTaskStep`, `Set-GenAITaskStepStatus`) for step selection and pure-copy status updates.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** UTF-8, BOM optional — do not add/strip BOMs (no encoding churn).
- **No code execution.** Writes are human-gated (the `y` confirm); the task `Goal`, step text, and model output are only sent-as-text, written to files on confirm, or committed. The `VerifyCommand` is **never referenced or run** here (SP4 owns that). The PS-syntax gate is a static AST parse, not execution. IL5 golden rule 5 stands.
- **Model id via resolution** `task.Model ?? $script:genAIActiveModel ?? (Get-GenAIDefaultModel)` — never hardcode a model string.
- **Provider choke point:** the only model call is `Invoke-GenAIBuildCall` (buffered, provider-agnostic).
- **Reuse `/apply`'s helpers as-is** — do not fork or modify `Get-GenAIApplyContext`, `Build-GenAIApplyMessages`, `ConvertFrom-GenAIApplyResponse`, `Get-GenAIApplyCritique`, `Test-GenAIApplyPowerShell`, `Write-GenAIApplyChangeSet`, `Get-/Format-GenAIGitDiffLine`, or the git helpers.
- **Pure helpers never mutate input** — `Get-GenAINextTaskStep`/`Set-GenAITaskStepStatus` return values/new arrays; snapshots come from `Set-GenAITaskState`.
- **Step schema** (from the store): `@{ Index=[int]; Description=[string]; Status=[string]; Result=[string] }`, `Status ∈ pending|active|done|failed|skipped`. "Next actionable" = first by `Index` with `Status ∉ {done, skipped}`.
- **`•` (U+2022)** is the established `Write-Host` bullet glyph — keep it.
- **Subagent task commits omit the Co-Authored-By trailer** (plain messages).

---

## File Structure

- Create: `Private/Get-GenAINextTaskStep.ps1` — pure step selector.
- Create: `Private/Set-GenAITaskStepStatus.ps1` — pure single-step status/result updater.
- Modify: `Public/Set-GenAITask.ps1` — new `Invoke-GenAITaskStep` action; `run` case in the dispatcher; help/usage/CBH/`-Description` updated to list `run`.
- Create: `tests/Private.TaskStepSelect.Tests.ps1`, `tests/Private.TaskStepStatus.Tests.ps1`, `tests/Public.TaskStep.Tests.ps1`.
- Modify: `CLAUDE.md` (Task 4) — one sentence on `/task run` in the Tasks bullet.

The module loader auto-dot-sources `Private\*.ps1`; exports are by Public-file basename, so the new private helpers stay internal with no manifest edits.

---

## Task 1: `Get-GenAINextTaskStep` (pure step selector)

**Files:**
- Create: `Private/Get-GenAINextTaskStep.ps1`
- Test: `tests/Private.TaskStepSelect.Tests.ps1`

**Interfaces:**
- Consumes: a task record hashtable with a `.Steps` array of step hashtables.
- Produces: `Get-GenAINextTaskStep -Task <hashtable>` → the first step hashtable (by `Index`) whose `Status ∉ {done,skipped}`, or `$null`.

- [ ] **Step 1: Write the failing test** — create `tests/Private.TaskStepSelect.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAINextTaskStep' {
    It 'returns the first pending step by Index' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'done'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'pending'; Result = '' }
                @{ Index = 2; Description = 'c'; Status = 'pending'; Result = '' }
            ) }
            (Get-GenAINextTaskStep -Task $task).Index | Should -Be 1
        }
    }
    It 'skips done and skipped, returning the first failed' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'skipped'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'done'; Result = '' }
                @{ Index = 2; Description = 'c'; Status = 'failed'; Result = '' }
            ) }
            (Get-GenAINextTaskStep -Task $task).Index | Should -Be 2
        }
    }
    It 'returns null when every step is done or skipped' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'done'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'skipped'; Result = '' }
            ) }
            Get-GenAINextTaskStep -Task $task | Should -BeNullOrEmpty
        }
    }
    It 'returns null for an empty step list' {
        InModuleScope PowerGenAI {
            Get-GenAINextTaskStep -Task @{ Steps = @() } | Should -BeNullOrEmpty
        }
    }
    It 'honors Index order even when the array is unsorted' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 2; Description = 'c'; Status = 'pending'; Result = '' }
                @{ Index = 0; Description = 'a'; Status = 'pending'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'done'; Result = '' }
            ) }
            (Get-GenAINextTaskStep -Task $task).Index | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskStepSelect.Tests.ps1 -Output Detailed"
```
Expected: FAIL — `Get-GenAINextTaskStep` is not defined yet (`CommandNotFoundException`).

- [ ] **Step 3: Implement** — create `Private/Get-GenAINextTaskStep.ps1`:

```powershell
function Get-GenAINextTaskStep {
    <#
    .SYNOPSIS
        Returns a task's next actionable step (first by Index whose Status is not done/skipped), or $null.
    .DESCRIPTION
        Pure. Sorts the task's Steps by Index and returns the first whose Status is neither 'done' nor
        'skipped' (so pending, failed, and a stale active are all actionable). $null when none remain or
        there are no steps. Does not mutate the task.
    .PARAMETER Task
        The task record hashtable (uses its .Steps array).
    .EXAMPLE
        Get-GenAINextTaskStep -Task $script:genAITaskActive
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $steps = @($Task.Steps)
    if ($steps.Count -eq 0) { return $null }
    foreach ($s in ($steps | Sort-Object { [int]$_.Index })) {
        if ([string]$s.Status -notin @('done', 'skipped')) { return $s }
    }
    return $null
}
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command. Expected: PASS (5/5).

- [ ] **Step 5: Commit**

```powershell
git add Private/Get-GenAINextTaskStep.ps1 tests/Private.TaskStepSelect.Tests.ps1
git commit -m "feat(task): Get-GenAINextTaskStep - select the next actionable step"
```

---

## Task 2: `Set-GenAITaskStepStatus` (pure single-step updater)

**Files:**
- Create: `Private/Set-GenAITaskStepStatus.ps1`
- Test: `tests/Private.TaskStepStatus.Tests.ps1`

**Interfaces:**
- Consumes: a `Steps` array of step hashtables.
- Produces: `Set-GenAITaskStepStatus -Steps <object[]> -Index <int> -Status <string> [-Result <string>]` → a **new** Steps array (hashtables) with only the step at `Index` changed (`Status`, and `Result` when supplied); all others copied unchanged. Input untouched.

- [ ] **Step 1: Write the failing test** — create `tests/Private.TaskStepStatus.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITaskStepStatus' {
    BeforeEach {
        $script:seed = @(
            @{ Index = 0; Description = 'a'; Status = 'pending'; Result = '' }
            @{ Index = 1; Description = 'b'; Status = 'pending'; Result = '' }
        )
    }
    It 'updates only the matching step status' {
        InModuleScope PowerGenAI {
            $out = Set-GenAITaskStepStatus -Steps $script:seed -Index 1 -Status 'done'
            ($out | Where-Object { $_.Index -eq 1 }).Status | Should -Be 'done'
            ($out | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'pending'
        }
    }
    It 'sets Result when supplied and keeps it when omitted' {
        InModuleScope PowerGenAI {
            $withResult = Set-GenAITaskStepStatus -Steps $script:seed -Index 0 -Status 'done' -Result 'applied: a.ps1'
            ($withResult | Where-Object { $_.Index -eq 0 }).Result | Should -Be 'applied: a.ps1'
            $noResult = Set-GenAITaskStepStatus -Steps $script:seed -Index 0 -Status 'skipped'
            ($noResult | Where-Object { $_.Index -eq 0 }).Result | Should -Be ''
        }
    }
    It 'does not mutate the input array' {
        InModuleScope PowerGenAI {
            $null = Set-GenAITaskStepStatus -Steps $script:seed -Index 0 -Status 'done'
            ($script:seed | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'pending'
        }
    }
    It 'is a no-op on an unknown Index (all steps unchanged)' {
        InModuleScope PowerGenAI {
            $out = Set-GenAITaskStepStatus -Steps $script:seed -Index 99 -Status 'done'
            @($out | Where-Object { $_.Status -ne 'pending' }).Count | Should -Be 0
            @($out).Count | Should -Be 2
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskStepStatus.Tests.ps1 -Output Detailed"
```
Expected: FAIL — `Set-GenAITaskStepStatus` not defined.

- [ ] **Step 3: Implement** — create `Private/Set-GenAITaskStepStatus.ps1`:

```powershell
function Set-GenAITaskStepStatus {
    <#
    .SYNOPSIS
        Returns a copy of a Steps array with one step's Status (and optionally Result) changed.
    .DESCRIPTION
        Pure. Rebuilds each step as a fresh hashtable; the step whose Index matches -Index gets the new
        Status (and Result when -Result is supplied, else its existing Result is kept). All other steps
        are copied unchanged. Does not mutate the input array. Unknown Index => every step copied as-is.
    .PARAMETER Steps
        The existing steps array.
    .PARAMETER Index
        The Index of the step to change.
    .PARAMETER Status
        The new status for that step.
    .PARAMETER Result
        Optional new Result for that step.
    .EXAMPLE
        Set-GenAITaskStepStatus -Steps $t.Steps -Index 0 -Status 'done' -Result 'applied: a.ps1'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Pure: returns a new steps array, mutates nothing.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object[]]$Steps,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Result
    )
    $hasResult = $PSBoundParameters.ContainsKey('Result')
    @(foreach ($s in @($Steps)) {
        if ([int]$s.Index -eq $Index) {
            @{
                Index = [int]$s.Index; Description = [string]$s.Description; Status = $Status
                Result = if ($hasResult) { [string]$Result } else { [string]$s.Result }
            }
        } else {
            @{ Index = [int]$s.Index; Description = [string]$s.Description; Status = [string]$s.Status; Result = [string]$s.Result }
        }
    })
}
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command. Expected: PASS (4/4).

- [ ] **Step 5: Commit**

```powershell
git add Private/Set-GenAITaskStepStatus.ps1 tests/Private.TaskStepStatus.Tests.ps1
git commit -m "feat(task): Set-GenAITaskStepStatus - pure single-step status/result update"
```

---

## Task 3: `Invoke-GenAITaskStep` action + `run` subcommand + tests

**Files:**
- Modify: `Public/Set-GenAITask.ps1`
- Test: `tests/Public.TaskStep.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAINextTaskStep` (Task 1), `Set-GenAITaskStepStatus` (Task 2), and the reused `/apply` + git + task-store helpers (see Global Constraints). `$script:genAITaskActive`, `$script:genAIActiveModel`, `$script:genAITuiState`.
- Produces: `Invoke-GenAITaskStep` (no params) — runs the active task's next actionable step; a `run` dispatcher case invokes it.

- [ ] **Step 1: Write the failing tests** — create `tests/Public.TaskStep.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITask /task run (Invoke-GenAITaskStep)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:taskRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAITaskPath { $script:taskRoot }
            Mock Write-Host { }
            $script:genAIActiveModel = 'test-model'
            $script:genAITuiState = $null
            # A task with two pending steps, working dir = TestDrive (exists)
            $rec = New-GenAITaskRecord -Name 'run1' -Goal 'do things' -WorkingDir $TestDrive -Now '2026-07-02T09:00:00'
            $rec.Status = 'active'
            $rec.Steps = @(
                @{ Index = 0; Description = 'first step'; Status = 'pending'; Result = '' }
                @{ Index = 1; Description = 'second step'; Status = 'pending'; Result = '' }
            )
            Save-GenAITask -Root $script:taskRoot -Task $rec
            $script:genAITaskActive = $rec
            # Pipeline mocks (defaults: clean generate, syntax OK, not a git repo)
            Mock Get-GenAIApplyContext { @{ TreePaths = @('a.ps1'); Files = @() } }
            Mock Build-GenAIApplyMessages { @(@{ role = 'user'; content = 'x' }) }
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"a.ps1","content":"# hi"}]}' }
            Mock ConvertFrom-GenAIApplyResponse { @([pscustomobject]@{ Path = 'a.ps1'; Content = '# hi' }) }
            Mock Get-GenAIApplyCritique { '' }
            Mock Test-GenAIApplyPowerShell { @{ Ok = $true; Errors = @() } }
            Mock Get-GenAIGitDiffLine { @('+ # hi') }
            Mock Format-GenAIGitDiffLine { @([pscustomobject]@{ Text = '+ # hi'; Color = 'Green' }) }
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            Mock Write-GenAIApplyChangeSet { @('a.ps1') }
        }
    }
    It 'applies the next step, marks it done, persists and audits' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'done'
            ($t.Steps | Where-Object { $_.Index -eq 1 }).Status | Should -Be 'pending'
            $script:genAITaskActive.Steps[0].Status | Should -Be 'done'
            Should -Invoke Write-GenAIApplyChangeSet -Times 1
            $audit = Join-Path (Join-Path $script:taskRoot (ConvertTo-GenAITaskSafeName -Name 'run1')) 'task-audit.jsonl'
            (Get-Content -LiteralPath $audit -Raw) | Should -Match 'step-applied'
        }
    }
    It 'skips the step on s and moves nothing else' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 's' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'skipped'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'leaves the step pending on decline and writes nothing' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'pending'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'marks the step failed when generation throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'gateway down' }
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'failed'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'marks the step failed when the PowerShell syntax gate fails' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIApplyPowerShell { @{ Ok = $false; Errors = @('parse error at line 1') } }
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'failed'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'does not call the model when every step is done or skipped' {
        InModuleScope PowerGenAI {
            $rec = $script:genAITaskActive
            $rec.Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'done'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'skipped'; Result = '' }
            )
            Save-GenAITask -Root $script:taskRoot -Task $rec
            $script:genAITaskActive = $rec
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            Should -Invoke Invoke-GenAIBuildCall -Times 0
        }
    }
    It 'reports when there is no active task' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Set-GenAITask -CommandInput 'run'
            Should -Invoke Invoke-GenAIBuildCall -Times 0
        }
    }
}
```

- [ ] **Step 2: Run the tests, verify they fail**

Run:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskStep.Tests.ps1 -Output Detailed"
```
Expected: FAIL — `run` is an unknown subcommand today (no step applied/failed/skipped; `Write-GenAIApplyChangeSet` never invoked), so the status assertions fail.

- [ ] **Step 3: Add the `Invoke-GenAITaskStep` function** to `Public/Set-GenAITask.ps1`

Insert this function immediately after the `Invoke-GenAITaskPlan` function (before the `Register-GenAISlashCommand` call at the bottom of the file):

```powershell
function Invoke-GenAITaskStep {
    <#
    .SYNOPSIS
        Runs the active task's next actionable step through the gated /apply pipeline (the /task run action).
    .DESCRIPTION
        Selects the first step whose Status is not done/skipped, composes an instruction from the task Goal +
        already-done steps + this step, asks the model (via Invoke-GenAIBuildCall) for a change-set against
        the task's WorkingDir, shows an advisory critique + a PS-syntax gate + a per-file diff, and on your
        confirm writes the files and marks the step done (y) / skipped (s) / leaves it pending (N). Model or
        gate failures mark the step failed (retryable). Offers a per-step git commit. Executes NOTHING - the
        VerifyCommand is never run here.
    .EXAMPLE
        Invoke-GenAITaskStep
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Gated writes only; no code execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user task record + human-gated file changes; executes no code.')]
    [CmdletBinding()]
    param()
    $active = $script:genAITaskActive
    if (-not $active) { Write-Host "`n• No active task. /task new <name> or /task switch <name> first.`n" -ForegroundColor Yellow; return }
    if (@($active.Steps).Count -eq 0) { Write-Host "`n• The active task has no steps yet. Run /task plan first.`n" -ForegroundColor Yellow; return }
    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-Host ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -ForegroundColor Yellow
        return
    }
    $step = Get-GenAINextTaskStep -Task $active
    if (-not $step) { Write-Host "`n• All steps are done or skipped - nothing to run.`n" -ForegroundColor Cyan; return }

    $stepIdx = [int]$step.Index
    $stepNum = $stepIdx + 1
    $total = @($active.Steps).Count
    $model = if ([string]$active.Model) { [string]$active.Model } elseif ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    $work = [string]$active.WorkingDir

    # Compose the instruction: overall goal + already-done steps + this step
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
        return
    }
    if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }

    if ($changes.Count -eq 0) {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'failed' -AuditEvent 'step-failed' -AuditExtra @{ error = 'no changes produced' }
        Write-Host ("`n• Step " + $stepNum + ": the model produced no file changes (marked failed; /task run to retry).`n") -ForegroundColor Yellow
        return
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
        return
    }

    Write-Host ("`nStep " + $stepNum + ' of ' + $total + ': ' + [string]$step.Description) -ForegroundColor Cyan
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
        $written = @(Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes)
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'done' -Result ('applied: ' + (@($written) -join ', ')) -AuditEvent 'step-applied' -AuditExtra @{ paths = @($written) }
        Write-Host ("`n• Applied step " + $stepNum + ' (' + $written.Count + ' file(s)).') -ForegroundColor Green
        if ($isRepo) {
            $c2 = (Read-GenAIPrompt -Prompt 'Commit now? (y / N / type a message)').Trim()
            if ($c2 -notmatch '^(n|no|)$') {
                $msg = if ($c2 -match '^(y|yes)$') { 'task ' + [string]$active.Name + ' step ' + $stepNum + ': ' + [string]$step.Description } else { $c2 }
                $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
                Add-GenAIGitFile -RepoPath $work -Path $written
                $id = New-GenAIGitCommit -RepoPath $work -Message $msg -Name $name -Email "$name@localhost"
                Write-Host ("`n• Committed " + $id.Substring(0, 7) + ': ' + $msg) -ForegroundColor Green
            }
        }
        Write-Host "`n• Next: /task run  (or /task show to review).`n" -ForegroundColor DarkGray
        return
    } elseif ($ans -eq 's') {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'skipped' -AuditEvent 'step-skipped'
        Write-Host ("`n• Skipped step " + $stepNum + ". Next: /task run.`n") -ForegroundColor Yellow
        return
    } else {
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'step-declined'; user = $env:USERNAME; step = $stepIdx }
        Write-Host ("`n• Stopped; step " + $stepNum + " left pending. /task run to retry.`n") -ForegroundColor DarkGray
        return
    }
}

function Set-GenAITaskStepOutcome {
    <#
    .SYNOPSIS
        Persists a single step's new status/result on the active task and audits it (helper for /task run).
    .DESCRIPTION
        Applies Set-GenAITaskStepStatus to the active task's Steps, snapshots via Set-GenAITaskState,
        reassigns $script:genAITaskActive, saves, and appends a task audit record. No code execution.
    .PARAMETER Active
        The active task record.
    .PARAMETER Index
        The step Index to update.
    .PARAMETER Status
        The new step status.
    .PARAMETER Result
        Optional step Result.
    .PARAMETER AuditEvent
        The audit event name (e.g. step-applied).
    .PARAMETER AuditExtra
        Optional extra keys merged into the audit record.
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Persists a record + audit line; no execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Persists a per-user task record + audit line; no code execution.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Active,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Result,
        [Parameter(Mandatory = $true)][string]$AuditEvent,
        [hashtable]$AuditExtra
    )
    $now = (Get-Date).ToString('o')
    $steps = if ($PSBoundParameters.ContainsKey('Result')) {
        Set-GenAITaskStepStatus -Steps @($Active.Steps) -Index $Index -Status $Status -Result $Result
    } else {
        Set-GenAITaskStepStatus -Steps @($Active.Steps) -Index $Index -Status $Status
    }
    $snap = Set-GenAITaskState -Task $Active -Steps $steps -Now $now
    $script:genAITaskActive = $snap
    Save-GenAITask -Task $snap
    $record = @{ time = $now; event = $AuditEvent; user = $env:USERNAME; step = $Index }
    if ($AuditExtra) { foreach ($k in $AuditExtra.Keys) { $record[$k] = $AuditExtra[$k] } }
    Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record $record
}
```

- [ ] **Step 4: Wire the `run` subcommand** in `Set-GenAITask`

In `Public/Set-GenAITask.ps1`, find the `'plan'` case:
```powershell
        'plan' { Invoke-GenAITaskPlan; return }
```
and add the `run` case immediately after it:
```powershell
        'plan' { Invoke-GenAITaskPlan; return }
        'run' { Invoke-GenAITaskStep; return }
```

- [ ] **Step 5: Surface `run` in help/usage/CBH/-Description**

Make these four text edits in `Public/Set-GenAITask.ps1` (add `run` to each list; no other changes):

1. CBH `.DESCRIPTION` line — change `new <name>, plan, show [name]` to `new <name>, plan, run, show [name]`.
2. The list-footer `Write-Host` in the `''/list` case — change `/task new <name> | plan | switch <name>` to `/task new <name> | plan | run | switch <name>`.
3. The `default` case usage — change `Usage: /task [list|new|plan|switch|show|pause|resume|done|abandon|rm]` to `Usage: /task [list|new|plan|run|switch|show|pause|resume|done|abandon|rm]`.
4. The `Register-GenAISlashCommand -Name 'task' -Description` string — change `(/task list|new|plan|switch|show|pause|resume|done|abandon|rm)` to `(/task list|new|plan|run|switch|show|pause|resume|done|abandon|rm)`.

- [ ] **Step 6: Run the tests, verify they pass**

Run:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskStep.Tests.ps1 -Output Detailed"
```
Expected: PASS (7/7). Also run the existing dispatcher tests to confirm no regression:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1 -Output Detailed"
```
Expected: PASS (12/12).

- [ ] **Step 7: Governance grep — confirm no execution sink**

Run:
```powershell
pwsh -NoProfile -Command "Select-String -Path ./Public/Set-GenAITask.ps1,./Private/Get-GenAINextTaskStep.ps1,./Private/Set-GenAITaskStepStatus.ps1 -Pattern 'Invoke-Expression','\biex\b','Invoke-Command','Start-Process','ScriptBlock]::Create','\.Invoke\(','VerifyCommand'"
```
Expected: **no matches** (the step runner never references `VerifyCommand` and has no execution sink; the only writes are `Write-GenAIApplyChangeSet` and the git commit). If `VerifyCommand` appears, it must be stored/displayed only — confirm it is never passed to an execution call.

- [ ] **Step 8: Commit**

```powershell
git add Public/Set-GenAITask.ps1 tests/Public.TaskStep.Tests.ps1
git commit -m "feat(task): /task run - gated step runner over the /apply pipeline"
```

---

## Task 4: CLAUDE.md note + full suite + lint

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: Add the `/task run` sentence to the Tasks bullet**

In `CLAUDE.md`, in the `- Tasks (orchestrator **sub-project 1**):` bullet, the last sentence currently ends `...leaves the active task alone.` (the single-active note). Append immediately after it (same bullet, one space):

```
`/task run` (sub-project 3) acts on the active task's next actionable step (first not `done`/`skipped`): it reuses the `/apply` pipeline against the task's `WorkingDir`/`Model` (generate → critique → PS-syntax gate → diff → human-gated write → mark the step `done`/`skipped`/`pending`/`failed` → optional per-step commit), then stops — **executing nothing** (the `VerifyCommand` stays inert until sub-project 4).
```

Make no other edits.

- [ ] **Step 2: Full Pester suite**

Run:
```powershell
./build.ps1 -Task Test
```
Expected: entire suite passes (0 failed). Record the count.

- [ ] **Step 3: Lint**

Run:
```powershell
./build.ps1 -Task Lint
```
Expected: **0 Error-severity**. Pre-existing Warnings are acceptable; introduce no new Error.

- [ ] **Step 4: Commit**

```powershell
git add CLAUDE.md
git commit -m "docs: note /task run (step runner, sub-project 3) in CLAUDE.md"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** cadence/next-step → Task 1 `Get-GenAINextTaskStep` + Task 3 selection; state machine (y/s/N→done/skipped/pending, error/gate→failed) → Task 3 action + `Set-GenAITaskStepOutcome` + tests; pure status update → Task 2; reuse `/apply` parameterized by task WorkingDir/Model → Task 3 Step 3; per-step commit + not-a-repo warning → Task 3 action; no-execution governance → Task 3 Step 7 grep + no `VerifyCommand` reference; docs → Task 4. All spec sections map to a task.

**Placeholder scan:** none — every code/test block is complete; every run command has an expected result.

**Type consistency:** step hashtables carry `Index/Description/Status/Result` (matches `Import-GenAITask`); `Get-GenAINextTaskStep -Task <hashtable>` → step hashtable/`$null`; `Set-GenAITaskStepStatus -Steps -Index -Status [-Result]` → new hashtable array; reused `/apply` signatures (`Get-GenAIApplyContext -WorkingDir -Instruction` → `@{TreePaths;Files}`; `ConvertFrom-GenAIApplyResponse` → objects with `.Path/.Content`; `Test-GenAIApplyPowerShell -Path -Content` → `@{Ok;Errors}`; `Write-GenAIApplyChangeSet -WorkingDir -Changes` → paths; `Test-GenAIGitRepo -RepoPath` → `@{IsRepo}`; `New-GenAIGitCommit -RepoPath -Message -Name -Email`) all match `Public/Invoke-GenAIApply.ps1`. `Set-GenAITaskStepOutcome` is defined in Task 3 and used only there.

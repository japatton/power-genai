# Orchestrator Sub-project 2: The Planner — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `/task plan` — the model decomposes the active task's Goal (+ repo tree) into an ordered step list you approve/regenerate/cancel, written into the task's `Steps` (all `pending`). Generates plan text; executes nothing.

**Architecture:** Mirror `/apply`: a pure message-builder (`Build-GenAITaskPlanMessages`) and a pure parser (`ConvertFrom-GenAITaskPlanResponse`), plus a thin gated action (`Invoke-GenAITaskPlan`) wired to a new `plan` subcommand in the existing `Set-GenAITask` dispatcher. Model calls go through `Invoke-GenAIBuildCall` (provider choke point).

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+**; ASCII-only source **except** the `•` bullet in `Write-Host` notices (established `/session` convention); **UTF-8 without BOM**.
- **Governance:** the only new capability is a **model call via `Invoke-GenAIBuildCall`** (the provider choke point). **NO execution** — the plan is stored as step-description text; nothing is run; `VerifyCommand` stays inert. No `Invoke-Expression`/`iex`/`& $`/`.Invoke(`/`Start-Process`.
- Step record shape (from sub-project 1): `@{ Index; Description; Status; Result }`, written as `Status='pending'`, `Result=''`, `Index` 0-based in order.
- Reuse existing helpers: `Invoke-GenAIBuildCall -Messages -Model -Temperature -MaxTokens` (returns assistant text; throws on failure); `Test-GenAIJsonModeSupport` (cached bool); `Get-GenAIGitWorkingFile -RepoPath <dir>` (repo tree paths); `Set-GenAITaskState -Task -Steps -Now`; `Save-GenAITask`; `Add-GenAITaskAuditRecord`; `Read-GenAIPrompt -Prompt`; `Start-GenAISpinner`/`Stop-GenAISpinner`; `Get-GenAIDefaultModel`.
- `/task plan` operates on `$script:genAITaskActive`; overwrites existing `Steps` only after a confirm.
- Tests: **never hit network/host**; mock `Invoke-GenAIBuildCall`, `Read-GenAIPrompt`, `Get-GenAIGitWorkingFile`, `Test-GenAIJsonModeSupport`, `Get-GenAITaskPath`. The spinner is guarded on `$script:genAITuiState` (unset in tests → skipped). Full suite + lint **0 Error-severity**.
- Each task ends with a commit; subagent task commits carry **no** Co-Authored-By trailer.

## File Structure

- `Private/Build-GenAITaskPlanMessages.ps1` (Task 1)
- `Private/ConvertFrom-GenAITaskPlanResponse.ps1` (Task 2)
- `Public/Set-GenAITask.ps1` — add `Invoke-GenAITaskPlan` + a `plan` case (Task 3)
- Tests: `Private.TaskPlanMessages.Tests.ps1` (T1), `Private.TaskPlanParse.Tests.ps1` (T2), `Public.TaskPlan.Tests.ps1` (T3)
- `CLAUDE.md` (Task 4)

---

### Task 1: `Build-GenAITaskPlanMessages` (pure message-builder)

**Files:**
- Create: `Private/Build-GenAITaskPlanMessages.ps1`
- Test: `tests/Private.TaskPlanMessages.Tests.ps1`

**Interfaces:**
- Produces: `Build-GenAITaskPlanMessages -Goal <s> [-RepoTree <s>] [-JsonMode <bool>] [-Feedback <s>]` → an OpenAI-style messages array `@( @{role='system';content}, @{role='user';content} )`. `-JsonMode $true` asks for a JSON object `{"steps":[{"description":...}]}`; `$false` asks for a numbered list. `-Feedback` (when non-empty) appends a revision instruction.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.TaskPlanMessages.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Build-GenAITaskPlanMessages' {
    It 'returns a system + user message and embeds the goal and repo tree' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'add a /foo command' -RepoTree "Public/A.ps1`nPublic/B.ps1" -JsonMode $true
            @($m).Count | Should -Be 2
            $m[0].role | Should -Be 'system'
            $m[1].role | Should -Be 'user'
            $m[1].content | Should -Match 'add a /foo command'
            $m[1].content | Should -Match 'Public/A\.ps1'
        }
    }
    It 'asks for a JSON steps object in JSON mode' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'g' -JsonMode $true
            $m[0].content | Should -Match '"steps"'
        }
    }
    It 'asks for a numbered list when not in JSON mode' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'g' -JsonMode $false
            $m[0].content | Should -Match 'numbered list'
            $m[0].content | Should -Not -Match '"steps"'
        }
    }
    It 'incorporates feedback when supplied' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'g' -JsonMode $true -Feedback 'fewer steps'
            $m[1].content | Should -Match 'fewer steps'
        }
    }
}
```

- [ ] **Step 2: Run it; confirm it FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskPlanMessages.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not defined.

- [ ] **Step 3: Create the builder**

`Private/Build-GenAITaskPlanMessages.ps1`:

```powershell
function Build-GenAITaskPlanMessages {
    <#
    .SYNOPSIS
        Compose the system+user messages for a /task plan generation call (pure).
    .DESCRIPTION
        Pure. Asks the model for a SMALL ordered list of concrete PowerShell-dev steps for -Goal, given
        the -RepoTree listing. -JsonMode $true requests a JSON object {"steps":[{"description":...}]};
        $false requests a numbered list. -Feedback (non-empty) appends a revision instruction (regenerate).
    .PARAMETER Goal
        The task goal.
    .PARAMETER RepoTree
        A newline-joined listing of the working-dir files (read-only context).
    .PARAMETER JsonMode
        Ask for a JSON steps object (else a numbered list).
    .PARAMETER Feedback
        Optional revision feedback from a regenerate.
    .EXAMPLE
        Build-GenAITaskPlanMessages -Goal 'add /foo' -RepoTree $tree -JsonMode $true
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Goal,
        [string]$RepoTree = '',
        [bool]$JsonMode = $true,
        [string]$Feedback = ''
    )
    $fmt = if ($JsonMode) {
        'Return ONLY a JSON object of the form {"steps":[{"description":"<one concrete step>"}]} and nothing else.'
    } else {
        'Return the plan as a numbered list, one concrete step per line, and nothing else.'
    }
    $sys = 'You are a senior PowerShell developer planning how to accomplish a development goal in an ' +
        'existing repository. Produce a SMALL ordered list of concrete, verifiable steps - each a single ' +
        'clear action (edit a specific file, add a function, write a test, update docs). Do not ' +
        'over-decompose and do not include shell commands to run. ' + $fmt
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine("Goal: $Goal")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Repo files:')
    [void]$sb.AppendLine($RepoTree)
    if (-not [string]::IsNullOrWhiteSpace($Feedback)) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("Revise the previous plan per this feedback: $Feedback")
    }
    return @(
        @{ role = 'system'; content = $sys }
        @{ role = 'user'; content = $sb.ToString() }
    )
}
```

- [ ] **Step 4: Run it; confirm it PASSES**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskPlanMessages.Tests.ps1 -Output Detailed"`
Expected: PASS (4/4).

- [ ] **Step 5: Commit**

```bash
git add Private/Build-GenAITaskPlanMessages.ps1 tests/Private.TaskPlanMessages.Tests.ps1
git commit -m "feat: task-plan message builder"
```

---

### Task 2: `ConvertFrom-GenAITaskPlanResponse` (pure parser)

**Files:**
- Create: `Private/ConvertFrom-GenAITaskPlanResponse.ps1`
- Test: `tests/Private.TaskPlanParse.Tests.ps1`

**Interfaces:**
- Produces: `ConvertFrom-GenAITaskPlanResponse -Text <s>` → `[string[]]` of trimmed step descriptions (in order). Parses a JSON `{steps:[{description}]}` (or `{steps:["..."]}`) after stripping a single surrounding fenced block; falls back to numbered/bulleted lines; drops blanks; returns `@()` when nothing parseable.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.TaskPlanParse.Tests.ps1` (uses a 4-backtick fence so the sample fenced input can contain triple backticks):

````powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'ConvertFrom-GenAITaskPlanResponse' {
    It 'parses a JSON steps object' {
        InModuleScope PowerGenAI {
            $t = '{"steps":[{"description":"first"},{"description":"second"}]}'
            $out = @(ConvertFrom-GenAITaskPlanResponse -Text $t)
            $out.Count | Should -Be 2
            $out[0] | Should -Be 'first'
            $out[1] | Should -Be 'second'
        }
    }
    It 'strips a surrounding fenced block before parsing JSON' {
        InModuleScope PowerGenAI {
            # single-quoted here-string: literal backticks, no PowerShell escaping. Closing '@ MUST be at column 0.
            $t = @'
```json
{"steps":[{"description":"only"}]}
```
'@
            $out = @(ConvertFrom-GenAITaskPlanResponse -Text $t)
            $out.Count | Should -Be 1
            $out[0] | Should -Be 'only'
        }
    }
    It 'falls back to a numbered list when the text is not JSON' {
        InModuleScope PowerGenAI {
            $t = "Here is the plan:`n1. do the first thing`n2) do the second`n- and a third"
            $out = @(ConvertFrom-GenAITaskPlanResponse -Text $t)
            $out.Count | Should -Be 3
            $out[0] | Should -Be 'do the first thing'
            $out[1] | Should -Be 'do the second'
            $out[2] | Should -Be 'and a third'
        }
    }
    It 'returns empty for junk with no steps' {
        InModuleScope PowerGenAI {
            @(ConvertFrom-GenAITaskPlanResponse -Text 'sorry, I cannot help').Count | Should -Be 0
        }
    }
}
````

- [ ] **Step 2: Run it; confirm it FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskPlanParse.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not defined.

- [ ] **Step 3: Create the parser** (4-backtick fence — the code contains a triple-backtick regex)

`Private/ConvertFrom-GenAITaskPlanResponse.ps1`:

````powershell
function ConvertFrom-GenAITaskPlanResponse {
    <#
    .SYNOPSIS
        Parse a model plan response into an ordered array of step-description strings (pure).
    .DESCRIPTION
        Pure and forgiving. Strips a single surrounding fenced block, then tries JSON
        {"steps":[{"description":...}]} (or a bare string array under "steps"); on failure falls back to
        numbered/bulleted lines (1. / 1) / - / *). Trims each, drops blanks. Returns @() when nothing parses.
    .PARAMETER Text
        The raw model output.
    .EXAMPLE
        ConvertFrom-GenAITaskPlanResponse -Text $modelText
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Text)
    $t = ([string]$Text).Trim()
    if ($t -match '(?s)^```[a-zA-Z]*\s*(.*?)\s*```\s*$') { $t = $Matches[1].Trim() }

    # 1) JSON { steps: [ {description} | "..." ] }
    try {
        $obj = $t | ConvertFrom-Json -ErrorAction Stop
        if ($obj -and $obj.steps) {
            $out = @(foreach ($s in @($obj.steps)) {
                    $d = if ($null -ne $s.description) { [string]$s.description } else { [string]$s }
                    $d = $d.Trim()
                    if ($d) { $d }
                })
            if ($out.Count -gt 0) { return $out }
        }
    } catch { }

    # 2) fallback: numbered / bulleted lines
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($line in ($t -split "`r?`n")) {
        $l = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($l)) { continue }
        $m = [regex]::Match($l, '^(?:\d+[\.\)]|[-*])\s+(.*)$')
        if ($m.Success) {
            $d = $m.Groups[1].Value.Trim()
            if ($d) { [void]$out.Add($d) }
        }
    }
    return $out.ToArray()
}
````

- [ ] **Step 4: Run it; confirm it PASSES**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskPlanParse.Tests.ps1 -Output Detailed"`
Expected: PASS (4/4).

- [ ] **Step 5: Commit**

```bash
git add Private/ConvertFrom-GenAITaskPlanResponse.ps1 tests/Private.TaskPlanParse.Tests.ps1
git commit -m "feat: task-plan response parser (json + numbered-list fallback)"
```

---

### Task 3: `/task plan` action

**Files:**
- Modify: `Public/Set-GenAITask.ps1` (add `Invoke-GenAITaskPlan` after `Switch-GenAITaskTo`; add a `'plan'` case to the `switch` in `Set-GenAITask`, immediately before `default`)
- Test: `tests/Public.TaskPlan.Tests.ps1`

**Interfaces:**
- Consumes: `Build-GenAITaskPlanMessages` (T1), `ConvertFrom-GenAITaskPlanResponse` (T2), `Invoke-GenAIBuildCall`, `Test-GenAIJsonModeSupport`, `Get-GenAIGitWorkingFile -RepoPath`, `Set-GenAITaskState`, `Save-GenAITask`, `Add-GenAITaskAuditRecord`, `Read-GenAIPrompt -Prompt`, `Start`/`Stop-GenAISpinner`, `Get-GenAIDefaultModel`, `$script:genAITaskActive`, `$script:genAITuiState`, `$script:genAIActiveModel`.
- Produces: `/task plan` populates `$script:genAITaskActive.Steps` (all `pending`) and persists + audits.

- [ ] **Step 1: Write the failing test**

Create `tests/Public.TaskPlan.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITask plan' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:taskRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAITaskPath { $script:taskRoot }
            Mock Write-Host { }
            Mock Get-GenAIGitWorkingFile { @('Public/A.ps1', 'Public/B.ps1') }
            Mock Test-GenAIJsonModeSupport { $true }
            Mock Invoke-GenAIBuildCall { '{"steps":[{"description":"step one"},{"description":"step two"}]}' }
            $script:genAITuiState = $null
            $script:genAIActiveModel = 'test-model'
            $rec = New-GenAITaskRecord -Name 'plantask' -Goal 'add a /foo command' -WorkingDir $TestDrive -Now '2026-07-01T09:00:00'
            $rec.Status = 'active'
            $script:genAITaskActive = $rec
            Save-GenAITask -Task $rec -Root $script:taskRoot
        }
    }
    It 'writes the approved plan into the active task Steps and persists it' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'plan'
            @($script:genAITaskActive.Steps).Count | Should -Be 2
            $script:genAITaskActive.Steps[0].Index | Should -Be 0
            $script:genAITaskActive.Steps[0].Description | Should -Be 'step one'
            $script:genAITaskActive.Steps[0].Status | Should -Be 'pending'
            $saved = Import-GenAITask -Name 'plantask' -Root $script:taskRoot
            @($saved.Steps).Count | Should -Be 2
            $saved.Steps[1].Description | Should -Be 'step two'
        }
    }
    It 'cancels without writing steps when not approved' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAITask -CommandInput 'plan'
            @($script:genAITaskActive.Steps).Count | Should -Be 0
        }
    }
    It 'does nothing when there is no active task' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'plan'
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
        }
    }
}
```

- [ ] **Step 2: Run it; confirm it FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskPlan.Tests.ps1 -Output Detailed"`
Expected: FAIL — `plan` not handled / `Invoke-GenAITaskPlan` not defined.

- [ ] **Step 3a: Add the `plan` case to the dispatcher switch**

In `Public/Set-GenAITask.ps1`, in the `switch ($sub)` inside `Set-GenAITask`, add this case immediately BEFORE the `default { ... }` case:

```powershell
        'plan' { Invoke-GenAITaskPlan; return }
```

- [ ] **Step 3b: Add the `Invoke-GenAITaskPlan` function**

In `Public/Set-GenAITask.ps1`, add this function AFTER the `Switch-GenAITaskTo` function and BEFORE the `Register-GenAISlashCommand -Name 'task' ...` call:

```powershell
function Invoke-GenAITaskPlan {
    <#
    .SYNOPSIS
        Generates, gates, and stores an ordered plan for the active task (the /task plan action).
    .DESCRIPTION
        Reads $script:genAITaskActive's Goal + working-dir file tree, asks the model (via the provider
        choke point Invoke-GenAIBuildCall) for an ordered step list, shows it, and on approval writes the
        steps into the task's Steps (all 'pending'). approve (y) / regenerate-with-feedback (r) / cancel.
        Generates plan TEXT only - it executes nothing.
    .EXAMPLE
        Invoke-GenAITaskPlan
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Model call only; no execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user task record; no code execution.')]
    [CmdletBinding()]
    param()
    $active = $script:genAITaskActive
    if (-not $active) { Write-Host "`n• No active task. /task new <name> or /task switch <name> first.`n" -ForegroundColor Yellow; return }
    if ([string]::IsNullOrWhiteSpace([string]$active.Goal)) { Write-Host "`n• The active task has no goal to plan.`n" -ForegroundColor Yellow; return }
    if (@($active.Steps).Count -gt 0) {
        $ow = (Read-GenAIPrompt -Prompt ("Task '" + [string]$active.Name + "' already has " + @($active.Steps).Count + " step(s). Replace them? (y/N)")).Trim()
        if ($ow -notmatch '^(y|yes)$') { Write-Host "`n• Keeping the existing plan.`n" -ForegroundColor DarkGray; return }
    }

    $tree = @(Get-GenAIGitWorkingFile -RepoPath ([string]$active.WorkingDir))
    if ($tree.Count -gt 300) { $tree = $tree[0..299] }
    $treeStr = (@($tree) -join "`n")
    $jsonMode = [bool](Test-GenAIJsonModeSupport)
    $model = if ([string]$active.Model) { [string]$active.Model } elseif ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    $feedback = ''

    while ($true) {
        $msgs = Build-GenAITaskPlanMessages -Goal ([string]$active.Goal) -RepoTree $treeStr -JsonMode $jsonMode -Feedback $feedback
        $spinner = $null
        $spinRow = 0
        if ($script:genAITuiState) { $spinRow = [int]$script:genAITuiState.Height - 1; $spinner = Start-GenAISpinner -Row $spinRow -Col 3 }
        $text = $null
        try {
            $text = Invoke-GenAIBuildCall -Messages $msgs -Model $model -Temperature 0.2 -MaxTokens 4000
        } catch {
            if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }
            Write-Host ("`n• Plan generation failed: " + $_.Exception.Message + "`n") -ForegroundColor Red
            $retry = (Read-GenAIPrompt -Prompt 'Try again? (y/N)').Trim()
            if ($retry -match '^(y|yes)$') { $feedback = ''; continue } else { return }
        }
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }

        $steps = @(ConvertFrom-GenAITaskPlanResponse -Text ([string]$text))
        if ($steps.Count -eq 0) {
            Write-Host "`n• The model returned no usable steps.`n" -ForegroundColor Yellow
            $again = (Read-GenAIPrompt -Prompt 'Regenerate? (y/N)').Trim()
            if ($again -match '^(y|yes)$') { $feedback = ''; continue } else { return }
        }

        Write-Host ("`nProposed plan (" + $steps.Count + " step(s)):") -ForegroundColor Cyan
        for ($i = 0; $i -lt $steps.Count; $i++) { Write-Host ("  " + ($i + 1).ToString().PadRight(3) + [string]$steps[$i]) -ForegroundColor Gray }
        $ans = (Read-GenAIPrompt -Prompt 'Approve this plan? (y save / r regenerate / N cancel)').Trim().ToLower()
        if ($ans -in @('y', 'yes')) {
            $stepRecs = @()
            for ($i = 0; $i -lt $steps.Count; $i++) { $stepRecs += @{ Index = $i; Description = [string]$steps[$i]; Status = 'pending'; Result = '' } }
            $now = (Get-Date).ToString('o')
            $snap = Set-GenAITaskState -Task $active -Steps $stepRecs -Now $now
            $script:genAITaskActive = $snap
            Save-GenAITask -Task $snap
            Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'planned'; user = $env:USERNAME; stepCount = $steps.Count }
            Write-Host ("`n• Saved a " + $steps.Count + "-step plan to task '" + [string]$snap.Name + "'.`n") -ForegroundColor Cyan
            return
        } elseif ($ans -eq 'r') {
            $feedback = (Read-GenAIPrompt -Prompt 'What should change?').Trim()
            continue
        } else {
            Write-Host "`n• Cancelled; the plan was not saved.`n" -ForegroundColor DarkGray
            return
        }
    }
}
```

Also update `Set-GenAITask`'s comment-based help `.DESCRIPTION` subcommand list to include `plan` (add `plan` after `new <name>`), and the `list` footer usage line to mention `plan` (optional but keep it consistent).

- [ ] **Step 4: Run it; confirm it PASSES**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskPlan.Tests.ps1 -Output Detailed"`
Expected: PASS (3/3). Also re-run the existing dispatcher tests to confirm no regression:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1 -Output Detailed"` → PASS.

- [ ] **Step 5: Governance grep + commit**

Run: `pwsh -NoProfile -Command "if (Select-String -Path ./Public/Set-GenAITask.ps1 -Pattern 'Invoke-Expression','\biex\b','\.Invoke\(','Start-Process' ) { 'FOUND' } else { 'CLEAN' }"` → expect `CLEAN` (the plan runs no code).

```bash
git add Public/Set-GenAITask.ps1 tests/Public.TaskPlan.Tests.ps1
git commit -m "feat: /task plan (model plans the goal into approved steps; no execution)"
```

---

### Task 4: Doc note + full suite + lint

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: Update CLAUDE.md**

In `CLAUDE.md`, in the Tasks bullet added by sub-project 1, append a short clause: `/task plan` asks the model (via the provider choke point) to decompose the task's goal (+ repo tree) into an ordered step list you approve/regenerate/cancel, written to the task's `Steps` — **generates plan text, executes nothing** (orchestrator **sub-project 2**). Keep it terse; match the file's style. Do NOT edit `docs/superpowers/**`.

- [ ] **Step 2: Full suite**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Test"`
Expected: 0 failures (baseline + the new TaskPlanMessages/TaskPlanParse/TaskPlan cases).

- [ ] **Step 3: Lint**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Lint"`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable).

- [ ] **Step 4: Commit**

```bash
git add CLAUDE.md
git commit -m "docs: note /task plan (orchestrator sub-project 2)"
```

---

## Self-Review

**1. Spec coverage:**
- `/task plan` on the active task (model → approve/regenerate/cancel → write Steps) → Task 3. ✅
- Pure message-builder (`Build-GenAITaskPlanMessages`, JSON vs numbered-list, feedback) → Task 1. ✅
- Pure parser (`ConvertFrom-GenAITaskPlanResponse`, JSON + fenced/numbered fallback, `@()` on junk) → Task 2. ✅
- Context = Goal + repo tree (`Get-GenAIGitWorkingFile`, capped 300) → Task 3. ✅
- Overwrite existing Steps after confirm → Task 3 (the `@($active.Steps).Count -gt 0` gate). ✅
- Steps written `pending`, indexed, persisted + audited `planned` → Task 3. ✅
- Governance: model call via `Invoke-GenAIBuildCall`; NO execution (grep in Task 3 Step 5). ✅
- No plan critique; approve gate is the review → Task 3 (no critique call). ✅
- Testing with mocks (Invoke-GenAIBuildCall/Read-GenAIPrompt/Get-GenAIGitWorkingFile/Test-GenAIJsonModeSupport/Get-GenAITaskPath); spinner guarded on `$script:genAITuiState` → Tasks 1-3. ✅
- Docs + full suite + lint → Task 4. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Every code step shows complete bodies; each test is runnable. The CLAUDE.md step is prose (surrounding text varies) but names the exact command + content. The 4-backtick fences in Task 2 are intentional (the code/tests contain triple-backtick fence handling).

**3. Type/name consistency:** `Build-GenAITaskPlanMessages -Goal -RepoTree -JsonMode -Feedback` and `ConvertFrom-GenAITaskPlanResponse -Text` (returns `string[]`) defined in T1/T2 and consumed identically in T3. Step records `@{ Index; Description; Status='pending'; Result='' }` match sub-project 1's shape (consumed by `Set-GenAITaskState -Steps`, round-tripped by `Import-GenAITask`). `$script:genAITaskActive` and the SP1 helpers (`Set-GenAITaskState`, `Save-GenAITask`, `Add-GenAITaskAuditRecord`) used with their real signatures. `Get-GenAIGitWorkingFile -RepoPath` and `Invoke-GenAIBuildCall -Messages -Model -Temperature -MaxTokens` match the live signatures.

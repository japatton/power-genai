# AI Apply — Plan B: /apply Command

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the `/apply <instruction>` command — gather context, ask the gateway for a JSON change-set, critique + PS-gate it, show a diff, confirm, auto-checkpoint, write, audit, and offer to commit.

**Architecture:** A context builder reads `@path`-referenced files + the repo tree and composes the prompt. The `/apply` command orchestrates generate → parse (Plan A) → advisory critique → PS gate (Plan A) → per-file diff → confirm → checkpoint → write (Plan A) → audit (Plan A) → offer commit, all wrapped in one error-catch. Never executes generated code.

**Tech Stack:** PowerShell 7.6+ (.NET 9), Plan-A helpers, engine + checkpoints + cockpit diff, `Invoke-GenAIBuildCall`, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **Never executes generated code.** Content goes only to the approved STARK gateway via the one provider layer (`Invoke-GenAIBuildCall`, model `Get-GenAIDefaultModel`). No model output is ever piped to `/run`/`!`.
- **Human confirm-before-apply** (single y/N for the whole change-set); **auto-checkpoint before any write** (`New-GenAICheckpoint`); **append-only audit** of every attempt (applied/declined/error); the **PS syntax gate** blocks broken PowerShell (abort, no write). Returned paths stay under the working dir (Plan A enforces this twice).
- JSON change-set is requested by **instructing JSON in the prompt** and parsing with `ConvertFrom-GenAIApplyResponse` (which strips fences) — no `response_format` plumbing.
- Output via `Write-GenAIOutput -Text -Color`. The command self-registers `/apply` (Action). Lint each impl `.ps1` → 0 Errors. UTF-8 (BOM-less; no literal non-ASCII).
- **Tests:** Pester 5, `InModuleScope PowerGenAI`. The working dir is a TestDrive engine repo; mock `Invoke-GenAIBuildCall`, `Get-GenAIApplyCritique`, `Read-GenAIPrompt`, `New-GenAICheckpoint`, `Add-GenAIApplyAuditRecord`, and `Write-GenAIOutput` so **no test calls the real gateway, writes the module's Logs, writes a real checkpoint, hits the network/host, or executes code.**
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Consumed (already merged)

- Plan A: `ConvertFrom-GenAIApplyResponse -Text` → `@{Path;Content}[]`; `Test-GenAIApplyPowerShell -Path -Content` → `@{Ok;Errors}`; `Write-GenAIApplyChangeSet -WorkingDir -Changes` → `string[]`; `Add-GenAIApplyAuditRecord -Record [-Path]`.
- Engine/cockpit/checkpoints: `Get-GenAIGitWorkingFile -RepoPath`; `Get-GenAIGitDiffLine -OldLines -NewLines`; `Format-GenAIGitDiffLine -DiffText` → `@{Text;Color}[]`; `Test-GenAIGitRepo -RepoPath`; `Add-GenAIGitFile -RepoPath -Path`; `New-GenAIGitCommit -RepoPath -Message [-Name] [-Email]`; `New-GenAICheckpoint -SessionName -WorkingDir [-Label] [-Messages]` → record (`.Id`).
- Gateway: `Invoke-GenAIBuildCall -Messages -Model -Temperature -MaxTokens` → text; `Get-GenAIDefaultModel`; `Get-GenAIFastModel`. Session: `$script:genAIActiveSession` (`.Name`), `$script:genAISessionWorkingDir`, `$script:genAIChatHistory`. `Read-GenAIPrompt -Prompt`; `Write-GenAIOutput -Text -Color`.

## File structure

- `Private/Get-GenAIApplyContext.ps1` — Task 1: context gather + prompt builder.
- `Private/Get-GenAIApplyCritique.ps1` + `Public/Invoke-GenAIApply.ps1` — Task 2.

Tests: `tests/Private.ApplyContext.Tests.ps1`, `tests/Public.Apply.Tests.ps1`.

---

### Task 1: Context builder (`Get-GenAIApplyContext` + `Build-GenAIApplyMessages`)

**Files:**
- Create: `Private/Get-GenAIApplyContext.ps1`
- Test: `tests/Private.ApplyContext.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitWorkingFile`.
- Produces:
  - `Get-GenAIApplyContext -WorkingDir <dir> -Instruction <string> [-MaxFileBytes <int=100000>] [-MaxTreeFiles <int=300>]` → `@{ TreePaths<string[]>; Files<@{Path;Content}[]> }`. `Files` = the content of each `@path` token in the instruction that exists under the working dir and is within `MaxFileBytes`; `TreePaths` = up to `MaxTreeFiles` repo-relative working files.
  - `Build-GenAIApplyMessages -Instruction <string> -Context <hashtable>` → an OpenAI-style messages array (system instructs a JSON change-set of full file contents; user carries the instruction + the tree + referenced file contents).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.ApplyContext.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIApplyContext' {
    It 'includes @-referenced file contents and the repo tree' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.ps1'), 'Write-Host hi')
            [System.IO.File]::WriteAllText((Join-Path $work 'b.txt'), 'other')
            $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction 'tidy up @a.ps1 please'
            ($ctx.Files | ForEach-Object Path) | Should -Contain 'a.ps1'
            ($ctx.Files | Where-Object Path -eq 'a.ps1').Content | Should -Be 'Write-Host hi'
            ($ctx.TreePaths | Sort-Object) | Should -Be @('a.ps1', 'b.txt')
        }
    }
    It 'ignores a @-reference that does not exist' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w2'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction 'create @new.ps1 from scratch'
            @($ctx.Files).Count | Should -Be 0
        }
    }
}

Describe 'Build-GenAIApplyMessages' {
    It 'builds system+user messages carrying the instruction and context' {
        InModuleScope PowerGenAI {
            $ctx = @{ TreePaths = @('a.ps1'); Files = @([pscustomobject]@{ Path = 'a.ps1'; Content = 'OLD' }) }
            $msgs = @(Build-GenAIApplyMessages -Instruction 'do the thing' -Context $ctx)
            $msgs.Count | Should -Be 2
            $msgs[0].role | Should -Be 'system'
            $msgs[0].content | Should -Match 'JSON'
            $msgs[1].content | Should -Match 'do the thing'
            $msgs[1].content | Should -Match 'OLD'
            $msgs[1].content | Should -Match 'a\.ps1'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyContext.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/Get-GenAIApplyContext.ps1`:

```powershell
function Get-GenAIApplyContext {
    <# .SYNOPSIS Gather @path-referenced file contents + the repo tree for an /apply prompt. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$Instruction,
        [int]$MaxFileBytes = 100000,
        [int]$MaxTreeFiles = 300
    )
    $files = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($m in [regex]::Matches($Instruction, '@([^\s]+)')) {
        $rel = ($m.Groups[1].Value -replace '\\', '/').Trim()
        if (-not $seen.Add($rel)) { continue }
        $abs = Join-Path $WorkingDir ($rel -replace '/', '\')
        if (Test-Path -LiteralPath $abs -PathType Leaf) {
            $bytes = [System.IO.File]::ReadAllBytes($abs)
            if ($bytes.Length -le $MaxFileBytes) {
                $files.Add([pscustomobject]@{ Path = $rel; Content = [System.Text.Encoding]::UTF8.GetString($bytes) })
            }
        }
    }
    $tree = @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir)
    if ($tree.Count -gt $MaxTreeFiles) { $tree = $tree[0..($MaxTreeFiles - 1)] }
    return @{ TreePaths = $tree; Files = $files.ToArray() }
}

function Build-GenAIApplyMessages {
    <# .SYNOPSIS Compose the system+user messages for an /apply generation call. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Instruction, [Parameter(Mandatory)][hashtable]$Context)
    $sys = 'You edit files in a software project. Return ONLY a JSON object of the form ' +
        '{"files":[{"path":"<repo-relative, forward slashes>","content":"<the COMPLETE new file>"}]} ' +
        'containing every file to create or modify. No prose, no markdown fences. Never use absolute paths or "..".'
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine("Instruction: $Instruction")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Repo files:')
    [void]$sb.AppendLine((@($Context.TreePaths) -join "`n"))
    foreach ($f in @($Context.Files)) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("--- $($f.Path) ---")
        [void]$sb.AppendLine([string]$f.Content)
    }
    return @(
        @{ role = 'system'; content = $sys }
        @{ role = 'user'; content = $sb.ToString() }
    )
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyContext.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIApplyContext.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Get-GenAIApplyContext.ps1 tests/Private.ApplyContext.Tests.ps1
git commit -m "feat: /apply context builder (@path refs + repo tree + prompt)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: The `/apply` command (`Get-GenAIApplyCritique` + `Invoke-GenAIApply`)

**Files:**
- Create: `Private/Get-GenAIApplyCritique.ps1`
- Create: `Public/Invoke-GenAIApply.ps1`
- Test: `tests/Public.Apply.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIApplyContext`/`Build-GenAIApplyMessages` (Task 1), `Invoke-GenAIBuildCall`, `Get-GenAIDefaultModel`/`Get-GenAIFastModel`, `ConvertFrom-GenAIApplyResponse`, `Test-GenAIApplyPowerShell`, `Get-GenAIGitDiffLine`, `Format-GenAIGitDiffLine`, `Read-GenAIPrompt`, `New-GenAICheckpoint`, `Write-GenAIApplyChangeSet`, `Add-GenAIApplyAuditRecord`, `Test-GenAIGitRepo`, `Add-GenAIGitFile`, `New-GenAIGitCommit`, `Write-GenAIOutput`.
- Produces:
  - `Get-GenAIApplyCritique -Changes <object[]> [-Model <string>]` → `string` advisory critique (`''` on any failure; never throws).
  - `Invoke-GenAIApply -CommandInput <string>` (registered `/apply`). Orchestrates the full gated flow; aborts (no write) on PS gate failure or declined confirm; auto-checkpoints before writing; audits every outcome; offers a commit when the working dir is a repo. Wrapped in try/catch → one clean red line.

- [ ] **Step 1: Write the failing test**

Create `tests/Public.Apply.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIApply (/apply)' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:work = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $script:work -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $script:work
            $script:genAISessionWorkingDir = $script:work
            $script:genAIActiveSession = @{ Name = 'sess' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' })
            # keep all side effects off the gateway / module Logs / real checkpoints
            Mock Get-GenAIApplyCritique { '' }
            Mock New-GenAICheckpoint { @{ Id = 7 } }
            Mock Add-GenAIApplyAuditRecord { }
            Mock Write-GenAIOutput { }
        }
    }
    It 'is registered as /apply' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('apply') | Should -BeTrue }
    }
    It 'applies the change-set on confirm, checkpoints first, and audits' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"out.txt","content":"GENERATED"}]}' }
            Mock Read-GenAIPrompt { 'n' } -ParameterFilter { $Prompt -match 'Commit' }
            Mock Read-GenAIPrompt { 'y' } -ParameterFilter { $Prompt -match 'Apply' }
            Invoke-GenAIApply -CommandInput 'make out.txt'
            [System.IO.File]::ReadAllText((Join-Path $script:work 'out.txt')) | Should -Be 'GENERATED'
            Should -Invoke New-GenAICheckpoint -Times 1 -Exactly
            Should -Invoke Add-GenAIApplyAuditRecord -ParameterFilter { $Record.decision -eq 'applied' }
        }
    }
    It 'writes nothing when the user declines' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"out.txt","content":"X"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIApply -CommandInput 'make out.txt'
            (Test-Path -LiteralPath (Join-Path $script:work 'out.txt')) | Should -BeFalse
            Should -Invoke New-GenAICheckpoint -Times 0 -Exactly
        }
    }
    It 'aborts (no write) when a .ps1 change has a syntax error' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"bad.ps1","content":"function {"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIApply -CommandInput 'add bad.ps1'
            (Test-Path -LiteralPath (Join-Path $script:work 'bad.ps1')) | Should -BeFalse
            Should -Invoke New-GenAICheckpoint -Times 0 -Exactly
        }
    }
    It 'commits when the user accepts the commit offer' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"c.txt","content":"data"}]}' }
            Mock Read-GenAIPrompt { 'y' } -ParameterFilter { $Prompt -match 'Apply' }
            Mock Read-GenAIPrompt { 'y' } -ParameterFilter { $Prompt -match 'Commit' }
            Invoke-GenAIApply -CommandInput 'add c.txt'
            @(Get-GenAIGitLog -RepoPath $script:work).Count | Should -Be 1
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Apply.Tests.ps1 -Output Detailed"`
Expected: FAIL — command not recognized.

- [ ] **Step 3: Write the implementations**

Create `Private/Get-GenAIApplyCritique.ps1`:

```powershell
function Get-GenAIApplyCritique {
    <# .SYNOPSIS Advisory, static (never-run) fast-model review of an /apply change-set; '' on failure. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Changes, [string]$Model)
    try {
        if (-not $Model) { $Model = Get-GenAIFastModel }
        $body = (@($Changes) | ForEach-Object { "File: $($_.Path)`n$($_.Content)" }) -join "`n`n"
        $msgs = @(
            @{ role = 'system'; content = 'Briefly review this proposed code change for obvious bugs or risks. Static review only - do NOT run it. 2-4 sentences; if it looks fine, say so.' }
            @{ role = 'user'; content = $body }
        )
        return ([string](Invoke-GenAIBuildCall -Messages $msgs -Model $Model -Temperature 0.2 -MaxTokens 300)).Trim()
    } catch { return '' }
}
```

Create `Public/Invoke-GenAIApply.ps1`:

```powershell
function Invoke-GenAIApply {
    <#
    .SYNOPSIS
        Draft a code change with AI, review the diff, and apply it on confirm - the /apply command.
    .DESCRIPTION
        Gathers context (@path files + repo tree), asks the gateway for a JSON change-set of full file
        contents, shows an advisory critique + a per-file diff, and on your y/N confirm auto-checkpoints
        then writes the files. PowerShell files are syntax-gated (a parse error aborts the whole apply).
        Every attempt is audited; a commit is offered afterward. Generated code is NEVER executed.
    .PARAMETER CommandInput
        The instruction (may reference files with @path).
    .EXAMPLE
        /apply add a -Verbose switch to @Get-Thing.ps1
    .NOTES
        PowerShell 7.6+. Registered as /apply.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $instruction = ([string]$CommandInput).Trim()
    if (-not $script:genAIActiveSession) { Write-GenAIOutput -Text "`n* No active session.`n" -Color 'Yellow'; return }
    if (-not $instruction) { Write-GenAIOutput -Text "`n* Usage: /apply <instruction>  (reference files with @path)`n" -Color 'Yellow'; return }
    $work = [string]$script:genAISessionWorkingDir
    $model = Get-GenAIDefaultModel

    try {
        $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction $instruction
        $messages = Build-GenAIApplyMessages -Instruction $instruction -Context $ctx
        $resp = Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 4000
        $changes = ConvertFrom-GenAIApplyResponse -Text ([string]$resp)

        $crit = Get-GenAIApplyCritique -Changes $changes
        if ($crit) { Write-GenAIOutput -Text "`nCritique:" -Color 'Cyan'; Write-GenAIOutput -Text $crit -Color 'Gray' }

        $gateFail = [System.Collections.Generic.List[string]]::new()
        foreach ($c in $changes) {
            $g = Test-GenAIApplyPowerShell -Path $c.Path -Content $c.Content
            if (-not $g.Ok) { $gateFail.Add("$($c.Path): $(@($g.Errors) -join '; ')") }
        }
        if ($gateFail.Count -gt 0) {
            Write-GenAIOutput -Text "`n* Aborted - PowerShell syntax errors:" -Color 'Red'
            foreach ($e in $gateFail) { Write-GenAIOutput -Text "  $e" -Color 'Red' }
            Add-GenAIApplyAuditRecord -Record @{ timestampUtc = (Get-Date).ToUniversalTime().ToString('o'); user = $env:USERNAME; instruction = $instruction; model = $model; paths = @($changes.Path); decision = 'error'; checkpointId = $null }
            return
        }

        foreach ($c in $changes) {
            $abs = Join-Path $work ($c.Path -replace '/', '\')
            $oldLines = if (Test-Path -LiteralPath $abs) { ([System.IO.File]::ReadAllText($abs) -replace "`r`n", "`n") -split "`n" } else { @() }
            $newLines = if ([string]::IsNullOrEmpty([string]$c.Content)) { @() } else { ([string]$c.Content -replace "`r`n", "`n") -split "`n" }
            Write-GenAIOutput -Text "`n--- $($c.Path)" -Color 'Cyan'
            foreach ($ln in (Format-GenAIGitDiffLine -DiffText ((Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"))) {
                Write-GenAIOutput -Text $ln.Text -Color $ln.Color
            }
        }

        $ans = Read-GenAIPrompt -Prompt "Apply $($changes.Count) file change(s)? (y/N)"
        if ($ans -notmatch '^(y|yes)$') {
            Write-GenAIOutput -Text "`n* Apply cancelled`n" -Color 'Yellow'
            Add-GenAIApplyAuditRecord -Record @{ timestampUtc = (Get-Date).ToUniversalTime().ToString('o'); user = $env:USERNAME; instruction = $instruction; model = $model; paths = @($changes.Path); decision = 'declined'; checkpointId = $null }
            return
        }

        $cp = New-GenAICheckpoint -SessionName ([string]$script:genAIActiveSession.Name) -WorkingDir $work -Label "before /apply: $instruction" -Messages @($script:genAIChatHistory)
        $written = Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes
        Add-GenAIApplyAuditRecord -Record @{ timestampUtc = (Get-Date).ToUniversalTime().ToString('o'); user = $env:USERNAME; instruction = $instruction; model = $model; paths = @($written); decision = 'applied'; checkpointId = $cp.Id }
        Write-GenAIOutput -Text "`n* Applied $($written.Count) file(s). Checkpoint #$($cp.Id) saved (undo: /checkpoint restore $($cp.Id)).`n" -Color 'Green'

        if ((Test-GenAIGitRepo -RepoPath $work).IsRepo) {
            $c2 = Read-GenAIPrompt -Prompt 'Commit now? (y / N / type a message)'
            if ($c2 -notmatch '^(n|no|)$') {
                $msg = if ($c2 -match '^(y|yes)$') { "apply: $instruction" } else { $c2.Trim() }
                $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
                Add-GenAIGitFile -RepoPath $work -Path $written
                $id = New-GenAIGitCommit -RepoPath $work -Message $msg -Name $name -Email "$name@localhost"
                Write-GenAIOutput -Text "`n* Committed $($id.Substring(0,7)): $msg`n" -Color 'Green'
            }
        }
    } catch {
        Write-GenAIOutput -Text "`n* apply: $($_.Exception.Message)`n" -Color 'Red'
    }
}

Register-GenAISlashCommand -Name 'apply' -Description 'Draft a code change with AI, review the diff, apply on confirm (/apply <instruction>)' -Type 'Action' -Action {
    param($CommandInput)
    Invoke-GenAIApply -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Apply.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Invoke-GenAIApply.ps1,./Private/Get-GenAIApplyCritique.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors (lint each file separately if the comma-list errors).

```
git add Public/Invoke-GenAIApply.ps1 Private/Get-GenAIApplyCritique.ps1 tests/Public.Apply.Tests.ps1
git commit -m "feat: /apply command (gated AI code changes)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- **Governance is the point:** generated code is never executed; the PS gate aborts before any write; the checkpoint is taken before the write; every outcome (applied/declined/error) is audited; the working dir is the only write target (Plan A's path guards).
- **Test safety:** the command tests mock `Invoke-GenAIBuildCall`, `Get-GenAIApplyCritique`, `Read-GenAIPrompt`, `New-GenAICheckpoint`, and `Add-GenAIApplyAuditRecord` — so no test reaches the real gateway, writes the module's `Logs\`, or persists a real checkpoint. The working dir is a TestDrive engine repo (commit works via the pure engine). Use `-ParameterFilter` on the prompt text to distinguish the Apply confirm from the Commit offer.
- The commit offer uses a typed message, or `apply: <instruction>` on a bare `y` (the cockpit's bare `/git commit` already offers AI-drafted messages — no extra gateway call here).
- JSON is requested in the prompt and parsed by `ConvertFrom-GenAIApplyResponse` (fence-tolerant); no `response_format` plumbing.
- Do not touch files other than those named per task.

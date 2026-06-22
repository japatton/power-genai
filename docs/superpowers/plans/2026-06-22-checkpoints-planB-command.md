# Session Checkpoints — Plan B: /checkpoint Command

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the `/checkpoint save|list|restore|rm` command over the snapshot layer — capturing conversation + workspace, restoring both (selectable), with confirm gates — plus a reusable save helper and a restore path-traversal guard.

**Architecture:** A reusable `New-GenAICheckpoint` helper snapshots the working dir (Plan A) and records the conversation in the index. The `/checkpoint` command dispatches save/list/restore/rm, captures/restores `$script:genAIChatHistory`, and confirms before overwriting files. A pure formatter renders the list. The Plan-A restore gains a defense-in-depth path guard.

**Tech Stack:** PowerShell 7.6+ (.NET 9), the Plan-A snapshot layer + engine, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **No `git.exe`** — the snapshot layer is pure engine. Repo/working dir = `$script:genAISessionWorkingDir`; session name = `$script:genAIActiveSession.Name`.
- Checkpoints are referenced by the index's monotonic integer **Id**.
- **Governance/safety:** restore overwrites working files → confirm via `Read-GenAIPrompt` unless `-Force`; `rm` confirms too. Restore is **additive** (files created since the snapshot are kept) — state this in the output. No model output executed.
- Output via `Write-GenAIOutput -Text -Color`. The command self-registers `/checkpoint` (Action). Lint each impl `.ps1` → 0 Errors. UTF-8 (BOM-less; no literal non-ASCII).
- **Tests MUST NOT touch real user data:** mock `Get-GenAICheckpointPath` to return a `TestDrive` dir and mock `Save-GenAIActiveSession` in every command test (otherwise a run would write under `%APPDATA%\PowerGenAI` / the real session registry). Build session state on `TestDrive`; mock `Read-GenAIPrompt`/`Write-GenAIOutput`. No git.exe/network.
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Building on (already merged — Plan A + engine)

- `Get-GenAICheckpointPath -SessionName [-Root]` → checkpoint dir; `Get-GenAICheckpointList -CheckpointDir`; `Add-GenAICheckpointRecord -CheckpointDir -Label -Commit -FileCount -Messages -Now` → record `@{Id;Label;Created;Commit;FileCount;Messages}`; `Get-GenAICheckpointRecord -CheckpointDir -Id`; `Remove-GenAICheckpointRecord -CheckpointDir -Id`.
- `Save-GenAIWorkspaceSnapshot -WorkingDir -StorePath -Message` → commit id; `Restore-GenAIWorkspaceSnapshot -WorkingDir -StorePath -CommitId`; `Get-GenAIGitWorkingFile -RepoPath`.
- `Save-GenAIActiveSession` (persists the active session); `Read-GenAIPrompt -Prompt`; `Write-GenAIOutput -Text -Color`. Session state: `$script:genAIActiveSession` (has `.Name`), `$script:genAISessionWorkingDir`, `$script:genAIChatHistory` (array of `@{role;content}`), `$script:genAIClaudeSessionId`.

## File structure

- `Private/Restore-GenAIWorkspaceSnapshot.ps1` — Task 1: add the path-traversal guard.
- `Private/New-GenAICheckpoint.ps1` + `Private/Format-GenAICheckpointList.ps1` — Task 2.
- `Public/Set-GenAICheckpoint.ps1` — Task 3: the command.

Tests: extend `tests/Private.WorkspaceSnapshot.Tests.ps1` (Task 1); `tests/Private.NewCheckpoint.Tests.ps1` (Task 2); `tests/Public.Checkpoint.Tests.ps1` (Task 3).

---

### Task 1: Restore path-traversal guard

**Files:**
- Modify: `Private/Restore-GenAIWorkspaceSnapshot.ps1`
- Test: `tests/Private.WorkspaceSnapshot.Tests.ps1` (add a Describe)

**Interfaces:**
- Consumes: `Write-GenAIGitObject`, `ConvertTo-GenAIGitTree` (engine, for the malicious-fixture test).
- Produces (modified): `Restore-GenAIWorkspaceSnapshot` skips any tree entry whose resolved absolute path is not under `$WorkingDir` (defense in depth — engine-produced snapshots never contain such paths, but a hand-authored store tree could).

- [ ] **Step 1: Write the failing test**

Add to `tests/Private.WorkspaceSnapshot.Tests.ps1`:

```powershell
Describe 'Restore-GenAIWorkspaceSnapshot path-traversal guard' {
    It 'does not write a file outside the working dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $store = Join-Path $TD 'gstore'
            $work = Join-Path $TD 'gwork'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $store '.git\objects') -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $store
            $blob = Write-GenAIGitObject -RepoPath $store -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes('evil'))
            # a tree entry whose name escapes the working dir (engine never produces this)
            $tree = ConvertTo-GenAIGitTree -RepoPath $store -Entries @([pscustomobject]@{ Path = '..\evil.txt'; Mode = '100644'; Id = $blob })
            $commitText = "tree $tree`nauthor A <a> 0 +0000`ncommitter A <a> 0 +0000`n`nx`n"
            $commit = Write-GenAIGitObject -RepoPath $store -Type 'commit' -Content ([System.Text.Encoding]::UTF8.GetBytes($commitText))
            Restore-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -CommitId $commit
            (Test-Path -LiteralPath (Join-Path $TD 'evil.txt')) | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WorkspaceSnapshot.Tests.ps1 -Output Detailed"`
Expected: FAIL — the entry is written to `<TD>\evil.txt` (escapes the working dir).

- [ ] **Step 3: Add the guard**

In `Private/Restore-GenAIWorkspaceSnapshot.ps1`, add a resolved-root check. Replace the loop body so it computes the absolute path, verifies it is under the working dir, and skips otherwise:

```powershell
    $root = ([System.IO.Path]::GetFullPath($WorkingDir)).TrimEnd('\') + '\'
    foreach ($e in (Expand-GenAIGitTree -RepoPath $StorePath -TreeId $tree)) {
        $abs = [System.IO.Path]::GetFullPath((Join-Path $WorkingDir ($e.Path -replace '/', '\')))
        if (-not $abs.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $blob = Get-GenAIGitObject -RepoPath $StorePath -Id $e.Id
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllBytes($abs, $blob.Content)
    }
```

(The `$tree` line above the loop — `$tree = (ConvertFrom-GenAIGitCommit ...).Tree` — stays as-is.)

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WorkspaceSnapshot.Tests.ps1 -Output Detailed"`
Expected: PASS (the new guard test + the existing save/restore round-trip).

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Restore-GenAIWorkspaceSnapshot.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Restore-GenAIWorkspaceSnapshot.ps1 tests/Private.WorkspaceSnapshot.Tests.ps1
git commit -m "fix: guard workspace restore against path traversal" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: `New-GenAICheckpoint` + list formatter

**Files:**
- Create: `Private/New-GenAICheckpoint.ps1`
- Create: `Private/Format-GenAICheckpointList.ps1`
- Test: `tests/Private.NewCheckpoint.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAICheckpointPath`, `Save-GenAIWorkspaceSnapshot`, `Add-GenAICheckpointRecord`, `Get-GenAIGitWorkingFile`.
- Produces:
  - `New-GenAICheckpoint -SessionName <string> -WorkingDir <dir> [-Label <string>] [-Messages <object[]>] [-Root <dir>]` → the new record. Resolves the checkpoint dir (`Get-GenAICheckpointPath`), snapshots the working dir into `<dir>\store`, and appends an index record (FileCount = count of non-ignored working files; Created = `(Get-Date).ToString('o')`). This is the reusable helper future auto-checkpoints call.
  - `Format-GenAICheckpointList -Checkpoints <object[]>` → `@{ Text; Color }[]` — one line per checkpoint `#<id>  <created>  files=<n>  <label>`, newest first; `(no checkpoints)` when empty. Pure.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.NewCheckpoint.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'New-GenAICheckpoint' {
    It 'snapshots the working dir and records the conversation' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $root = Join-Path $TD 'reg'
            $work = Join-Path $TD 'work'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), 'A')
            [System.IO.File]::WriteAllText((Join-Path $work 'b.txt'), 'B')
            $rec = New-GenAICheckpoint -SessionName 'sess' -WorkingDir $work -Label 'wip' -Messages @(@{ role = 'user'; content = 'hi' }) -Root $root
            $rec.Id | Should -Be 1
            $rec.Label | Should -Be 'wip'
            $rec.FileCount | Should -Be 2
            $rec.Commit | Should -Match '^[0-9a-f]{40}$'
            @($rec.Messages).Count | Should -Be 1
            # second checkpoint increments the id and persists in the index
            $rec2 = New-GenAICheckpoint -SessionName 'sess' -WorkingDir $work -Label '' -Messages @() -Root $root
            $rec2.Id | Should -Be 2
            $cpDir = Get-GenAICheckpointPath -SessionName 'sess' -Root $root
            @(Get-GenAICheckpointList -CheckpointDir $cpDir).Count | Should -Be 2
        }
    }
}

Describe 'Format-GenAICheckpointList' {
    It 'renders newest-first with id, files, label' {
        InModuleScope PowerGenAI {
            $cps = @(
                [pscustomobject]@{ Id = 1; Created = '2026-06-22T00:00:00'; FileCount = 2; Label = 'first' }
                [pscustomobject]@{ Id = 2; Created = '2026-06-22T00:01:00'; FileCount = 3; Label = 'second' }
            )
            $rows = @(Format-GenAICheckpointList -Checkpoints $cps)
            $joined = ($rows | ForEach-Object Text) -join "`n"
            $joined | Should -Match '#2'
            $joined | Should -Match 'second'
            $joined | Should -Match 'files=3'
            $joined.IndexOf('#2') | Should -BeLessThan $joined.IndexOf('#1')
        }
    }
    It 'reports an empty list' {
        InModuleScope PowerGenAI {
            (@(Format-GenAICheckpointList -Checkpoints @())[0].Text) | Should -Match 'no checkpoints'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.NewCheckpoint.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementations**

Create `Private/New-GenAICheckpoint.ps1`:

```powershell
function New-GenAICheckpoint {
    <# .SYNOPSIS Snapshot the working dir + capture the conversation as a new checkpoint record. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SessionName,
        [Parameter(Mandatory)][string]$WorkingDir,
        [string]$Label = '',
        [object[]]$Messages = @(),
        [string]$Root
    )
    $cpDir = if ($Root) { Get-GenAICheckpointPath -SessionName $SessionName -Root $Root } else { Get-GenAICheckpointPath -SessionName $SessionName }
    $store = Join-Path $cpDir 'store'
    $fileCount = @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir).Count
    $message = if ([string]::IsNullOrWhiteSpace($Label)) { 'checkpoint' } else { $Label }
    $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $WorkingDir -StorePath $store -Message $message
    return (Add-GenAICheckpointRecord -CheckpointDir $cpDir -Label $Label -Commit $commit -FileCount $fileCount -Messages $Messages -Now ((Get-Date).ToString('o')))
}
```

Create `Private/Format-GenAICheckpointList.ps1`:

```powershell
function Format-GenAICheckpointList {
    <# .SYNOPSIS Render checkpoint records into colored @{ Text; Color } lines, newest first. #>
    [CmdletBinding()]
    param([object[]]$Checkpoints = @())
    $cps = @($Checkpoints)
    if ($cps.Count -eq 0) { return @(@{ Text = '(no checkpoints)'; Color = 'DarkGray' }) }
    $lines = [System.Collections.Generic.List[object]]::new()
    foreach ($c in ($cps | Sort-Object { [int]$_.Id } -Descending)) {
        $label = [string]$c.Label
        $lines.Add(@{ Text = ("#$($c.Id)  $($c.Created)  files=$($c.FileCount)  $label").TrimEnd(); Color = 'Gray' })
    }
    return $lines.ToArray()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.NewCheckpoint.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Lint both new files → 0 Errors.

```
git add Private/New-GenAICheckpoint.ps1 Private/Format-GenAICheckpointList.ps1 tests/Private.NewCheckpoint.Tests.ps1
git commit -m "feat: New-GenAICheckpoint helper + checkpoint list formatter" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: `/checkpoint` command

**Files:**
- Create: `Public/Set-GenAICheckpoint.ps1`
- Test: `tests/Public.Checkpoint.Tests.ps1`

**Interfaces:**
- Consumes: `New-GenAICheckpoint`, `Get-GenAICheckpointPath`, `Get-GenAICheckpointList`, `Get-GenAICheckpointRecord`, `Remove-GenAICheckpointRecord`, `Restore-GenAIWorkspaceSnapshot`, `Format-GenAICheckpointList`, `Save-GenAIActiveSession`, `Read-GenAIPrompt`, `Write-GenAIOutput`.
- Produces: `Set-GenAICheckpoint -CommandInput <string>` (registered `/checkpoint`). Subcommands: `save [label]`, `list` (default), `restore <id> [-Files|-Chat|-Force]`, `rm <id>`. Restore default = conversation + workspace; `-Files` = workspace only; `-Chat` = conversation only. Confirms (unless `-Force`) before a workspace restore; confirms before `rm`. Conversation restore replaces `$script:genAIChatHistory`, resets `$script:genAIClaudeSessionId`, and calls `Save-GenAIActiveSession`.

- [ ] **Step 1: Write the failing test**

Create `tests/Public.Checkpoint.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAICheckpoint (/checkpoint)' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:CpRoot = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            $work = Join-Path $script:CpRoot 'work'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), 'orig')
            $script:genAISessionWorkingDir = $work
            $script:genAIActiveSession = @{ Name = 'sess' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'first' })
            # redirect checkpoint storage to TestDrive + never persist the real session
            Mock Get-GenAICheckpointPath { Join-Path $script:CpRoot 'cp' }
            Mock Save-GenAIActiveSession { }
            Mock Write-GenAIOutput { }
        }
    }
    It 'is registered as /checkpoint' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('checkpoint') | Should -BeTrue }
    }
    It 'save creates a checkpoint then list shows it' {
        InModuleScope PowerGenAI {
            Invoke-Expression 'Set-GenAICheckpoint -CommandInput "save my work"'
            $cpDir = Join-Path $script:CpRoot 'cp'
            @(Get-GenAICheckpointList -CheckpointDir $cpDir).Count | Should -Be 1
            (Get-GenAICheckpointList -CheckpointDir $cpDir)[0].Label | Should -Be 'my work'
        }
    }
    It 'restore brings back files and conversation (confirmed)' {
        InModuleScope PowerGenAI {
            Set-GenAICheckpoint -CommandInput 'save snap'
            # change file + conversation after the checkpoint
            [System.IO.File]::WriteAllText((Join-Path $script:genAISessionWorkingDir 'a.txt'), 'CHANGED')
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'later' })
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAICheckpoint -CommandInput 'restore 1'
            [System.IO.File]::ReadAllText((Join-Path $script:genAISessionWorkingDir 'a.txt')) | Should -Be 'orig'
            @($script:genAIChatHistory)[0].content | Should -Be 'first'
        }
    }
    It 'restore -Chat leaves files untouched' {
        InModuleScope PowerGenAI {
            Set-GenAICheckpoint -CommandInput 'save snap'
            [System.IO.File]::WriteAllText((Join-Path $script:genAISessionWorkingDir 'a.txt'), 'CHANGED')
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'later' })
            Set-GenAICheckpoint -CommandInput 'restore 1 -Chat'
            [System.IO.File]::ReadAllText((Join-Path $script:genAISessionWorkingDir 'a.txt')) | Should -Be 'CHANGED'
            @($script:genAIChatHistory)[0].content | Should -Be 'first'
        }
    }
    It 'rm removes a checkpoint (confirmed)' {
        InModuleScope PowerGenAI {
            Set-GenAICheckpoint -CommandInput 'save snap'
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAICheckpoint -CommandInput 'rm 1'
            $cpDir = Join-Path $script:CpRoot 'cp'
            @(Get-GenAICheckpointList -CheckpointDir $cpDir).Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Checkpoint.Tests.ps1 -Output Detailed"`
Expected: FAIL — command not recognized.

- [ ] **Step 3: Write the implementation**

Create `Public/Set-GenAICheckpoint.ps1`:

```powershell
function Set-GenAICheckpoint {
    <#
    .SYNOPSIS
        Save/list/restore/remove session checkpoints (conversation + workspace) - the /checkpoint command.
    .DESCRIPTION
        save [label] snapshots the working dir + conversation; list shows them; restore <id> brings both
        back (-Files = workspace only, -Chat = conversation only) after a confirm (unless -Force; workspace
        restore is additive - files added since are kept); rm <id> deletes a checkpoint record. No git.exe.
    .PARAMETER CommandInput
        The argument string after /checkpoint.
    .EXAMPLE
        /checkpoint save before refactor
    .NOTES
        PowerShell 7.6+. Registered as /checkpoint.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim()
    $sub = if ($arg) { ($arg -split '\s+', 2)[0].ToLowerInvariant() } else { 'list' }
    $rest = if ($arg -and $arg -match '\s') { ($arg -split '\s+', 2)[1] } else { '' }

    if (-not $script:genAIActiveSession) {
        Write-GenAIOutput -Text "`n* No active session.`n" -Color 'Yellow'; return
    }
    $name = [string]$script:genAIActiveSession.Name
    $work = [string]$script:genAISessionWorkingDir
    $cpDir = Get-GenAICheckpointPath -SessionName $name

    try {
        switch ($sub) {
            'save' {
                $label = $rest.Trim().Trim('"')
                $rec = New-GenAICheckpoint -SessionName $name -WorkingDir $work -Label $label -Messages @($script:genAIChatHistory)
                Write-GenAIOutput -Text "`n* Saved checkpoint #$($rec.Id) ($($rec.FileCount) files)$(if ($label) { ': ' + $label })`n" -Color 'Green'
            }
            'list' {
                $list = @(Get-GenAICheckpointList -CheckpointDir $cpDir)
                Write-GenAIOutput -Text '' -Color 'Gray'
                foreach ($ln in (Format-GenAICheckpointList -Checkpoints $list)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
                Write-GenAIOutput -Text '' -Color 'Gray'
            }
            'restore' {
                $tokens = @($rest -split '\s+' | Where-Object { $_ })
                $id = 0
                foreach ($t in $tokens) { if ($t -match '^\d+$') { $id = [int]$t; break } }
                $files = [bool]($tokens | Where-Object { $_ -match '^-files$' })
                $chat = [bool]($tokens | Where-Object { $_ -match '^-chat$' })
                $force = [bool]($tokens | Where-Object { $_ -match '^-force$' })
                if ($id -le 0) { Write-GenAIOutput -Text "`n* Usage: /checkpoint restore <id> [-Files|-Chat|-Force]`n" -Color 'Yellow'; break }
                $rec = Get-GenAICheckpointRecord -CheckpointDir $cpDir -Id $id
                if (-not $rec) { Write-GenAIOutput -Text "`n* No checkpoint #$id`n" -Color 'Red'; break }
                $doFiles = -not $chat
                $doChat = -not $files
                if ($doFiles -and -not $force) {
                    $ans = Read-GenAIPrompt -Prompt "Restore checkpoint #$id over the working dir? (additive; y/N)"
                    if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n* Restore cancelled`n" -Color 'Yellow'; break }
                }
                if ($doFiles) {
                    Restore-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath (Join-Path $cpDir 'store') -CommitId ([string]$rec.Commit)
                }
                if ($doChat) {
                    $script:genAIChatHistory = @($rec.Messages | ForEach-Object { @{ role = [string]$_.role; content = [string]$_.content } })
                    $script:genAIClaudeSessionId = $null
                }
                Save-GenAIActiveSession
                $what = if ($doFiles -and $doChat) { 'workspace + conversation' } elseif ($doFiles) { 'workspace' } else { 'conversation' }
                Write-GenAIOutput -Text "`n* Restored checkpoint #$id ($what)`n" -Color 'Green'
            }
            'rm' {
                $id = 0; if ($rest.Trim() -match '^\d+') { $id = [int]($rest.Trim() -replace '\D.*$', '') }
                if ($id -le 0) { Write-GenAIOutput -Text "`n* Usage: /checkpoint rm <id>`n" -Color 'Yellow'; break }
                if (-not (Get-GenAICheckpointRecord -CheckpointDir $cpDir -Id $id)) { Write-GenAIOutput -Text "`n* No checkpoint #$id`n" -Color 'Red'; break }
                $ans = Read-GenAIPrompt -Prompt "Delete checkpoint #$id? (y/N)"
                if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n* Cancelled`n" -Color 'Yellow'; break }
                [void](Remove-GenAICheckpointRecord -CheckpointDir $cpDir -Id $id)
                Write-GenAIOutput -Text "`n* Removed checkpoint #$id`n" -Color 'Yellow'
            }
            default { Write-GenAIOutput -Text "`n* Unknown /checkpoint subcommand '$sub'`n" -Color 'Red' }
        }
    } catch {
        Write-GenAIOutput -Text "`n* checkpoint: $($_.Exception.Message)`n" -Color 'Red'
    }
}

Register-GenAISlashCommand -Name 'checkpoint' -Description 'Save/restore conversation+workspace snapshots (/checkpoint save|list|restore <id>|rm <id>)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAICheckpoint -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Checkpoint.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Set-GenAICheckpoint.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Public/Set-GenAICheckpoint.ps1 tests/Public.Checkpoint.Tests.ps1
git commit -m "feat: /checkpoint command (save/list/restore/rm)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- **Critical test safety:** every `/checkpoint` test mocks `Get-GenAICheckpointPath` (→ a `TestDrive` dir) AND `Save-GenAIActiveSession`. Without those, a test run writes under `%APPDATA%\PowerGenAI` and could persist the dev's real session — never allow that.
- No `git.exe`; the snapshot layer is pure engine. Tests need no git.
- Restore flag semantics: default both; `-Files` = workspace only; `-Chat` = conversation only (`$doFiles = -not $chat`, `$doChat = -not $files`). Confirm only gates the workspace restore (unless `-Force`).
- Conversation restore normalizes records back to `@{ role; content }` hashtables (the live history shape) and resets `$script:genAIClaudeSessionId` (matching `/rewind`/`/compact`).
- `Set-GenAICheckpoint` wraps the dispatch in try/catch → one clean red line (same pattern as `/git`).
- Do not touch files other than those named per task.

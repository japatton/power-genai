# Session Checkpoints — Plan A: Snapshot Layer

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the checkpoint snapshot layer — a per-session checkpoint path + JSON index store, and `Save`/`Restore` of the working-dir files into/out of an engine-managed store — all `Private/`, no UI.

**Architecture:** A checkpoint dir per session (`<sessionRegistry>\<safe>\checkpoints`) holds a git store (`store\`) and an `index.json`. Saving snapshots the working dir into the store by reusing engine primitives (`Get-GenAIGitWorkingFile` → blobs → `Write-GenAIGitIndex` → `New-GenAIGitCommit`); restoring writes a store commit's tree back into the working dir. The index records each checkpoint (id, label, time, store commit, file count, conversation).

**Tech Stack:** PowerShell 7.6+ (.NET 9), the existing `Private/GenAIGit*.ps1` engine, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **No `git.exe`** — reuse the pure-PowerShell engine. The working dir and the store are SEPARATE: read files from the working dir, write objects to the store (`-RepoPath` = the store).
- All snapshot code is `Private/` (ships to IL5). Tests are `tests/` (dev-only). Runtime data (store + index) lives under `%APPDATA%\PowerGenAI\Sessions\<safe>\checkpoints\` — never deployed.
- Functions take explicit paths (`-WorkingDir`, `-StorePath`, `-CheckpointDir`); no ambient cwd. Return structured objects; throw clear messages only on genuine corruption.
- Restore is **additive** — it writes the snapshot's files over the working dir but does NOT delete working-dir files absent from the snapshot.
- Lint each impl `.ps1` → 0 Errors (Warnings OK). UTF-8 (BOM-less; no literal non-ASCII).
- Tests: Pester 5, `InModuleScope PowerGenAI`, `Import-PowerGenAIForTest`. Build the working dir + store on `TestDrive`; **no git.exe, no network** (the engine is pure).
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Engine consumed (already merged)

`Initialize-GenAIGitRepo -RepoPath`; `Get-GenAIGitWorkingFile -RepoPath` → string[] (non-ignored repo-relative files, skips `.git`); `Write-GenAIGitObject -RepoPath -Type -Content` → id; `Write-GenAIGitIndex -RepoPath -Entries` (entries `@{Path;Mode;Id;Size}`); `New-GenAIGitCommit -RepoPath -Message [-Name] [-Email]` → commit id; `Get-GenAIGitObject -RepoPath -Id` → `@{Type;Content}`; `ConvertFrom-GenAIGitCommit -Content` → `@{Tree;...}`; `Expand-GenAIGitTree -RepoPath -TreeId` → `@{Path;Mode;Id}[]`; `Get-GenAISessionPath` → the session registry dir; `ConvertTo-GenAISessionSafeName -Name` → filesystem-safe name.

## File structure

- `Private/Get-GenAICheckpointPath.ps1` — Task 1: checkpoint dir resolver.
- `Private/GenAICheckpointIndex.ps1` — Task 1: index read/write + record add/get/remove (one cohesive file).
- `Private/Save-GenAIWorkspaceSnapshot.ps1` — Task 2.
- `Private/Restore-GenAIWorkspaceSnapshot.ps1` — Task 3.

Tests: `tests/Private.CheckpointIndex.Tests.ps1`, `tests/Private.WorkspaceSnapshot.Tests.ps1` (Tasks 2+3 share it).

---

### Task 1: Checkpoint path + index store

**Files:**
- Create: `Private/Get-GenAICheckpointPath.ps1`
- Create: `Private/GenAICheckpointIndex.ps1`
- Test: `tests/Private.CheckpointIndex.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAISessionPath`, `ConvertTo-GenAISessionSafeName`.
- Produces:
  - `Get-GenAICheckpointPath -SessionName <string> [-Root <dir>]` → the checkpoint dir `<Root>\<safe>\checkpoints` (Root defaults to `Get-GenAISessionPath`). Does not create it.
  - `Add-GenAICheckpointRecord -CheckpointDir <dir> -Label <string> -Commit <string> -FileCount <int> -Messages <object[]> -Now <string>` → the appended record `@{ Id<int>; Label; Created; Commit; FileCount; Messages }` (Id = current max + 1, starting at 1). Creates `index.json` if absent.
  - `Get-GenAICheckpointList -CheckpointDir <dir>` → `object[]` of records (ascending Id), `@()` if no index.
  - `Get-GenAICheckpointRecord -CheckpointDir <dir> -Id <int>` → the record or `$null`.
  - `Remove-GenAICheckpointRecord -CheckpointDir <dir> -Id <int>` → `[bool]` (true if removed).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.CheckpointIndex.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAICheckpointPath' {
    It 'builds <root>\<safe>\checkpoints' {
        InModuleScope PowerGenAI {
            $p = Get-GenAICheckpointPath -SessionName 'My Proj' -Root 'C:\reg'
            $p | Should -Be (Join-Path (Join-Path 'C:\reg' (ConvertTo-GenAISessionSafeName -Name 'My Proj')) 'checkpoints')
        }
    }
}

Describe 'Checkpoint index store' {
    It 'adds records with monotonic ids and lists them' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $cp = Join-Path $TD 'cp'
            New-Item -ItemType Directory -Path $cp -Force | Out-Null
            $r1 = Add-GenAICheckpointRecord -CheckpointDir $cp -Label 'one' -Commit ('a' * 40) -FileCount 2 -Messages @(@{ role = 'user'; content = 'hi' }) -Now '2026-06-22T00:00:00'
            $r2 = Add-GenAICheckpointRecord -CheckpointDir $cp -Label 'two' -Commit ('b' * 40) -FileCount 3 -Messages @() -Now '2026-06-22T00:01:00'
            $r1.Id | Should -Be 1
            $r2.Id | Should -Be 2
            $list = @(Get-GenAICheckpointList -CheckpointDir $cp)
            $list.Count | Should -Be 2
            $list[0].Label | Should -Be 'one'
            (Get-GenAICheckpointRecord -CheckpointDir $cp -Id 2).Commit | Should -Be ('b' * 40)
            @((Get-GenAICheckpointRecord -CheckpointDir $cp -Id 1).Messages).Count | Should -Be 1
        }
    }
    It 'removes a record by id' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $cp = Join-Path $TD 'cp2'
            New-Item -ItemType Directory -Path $cp -Force | Out-Null
            Add-GenAICheckpointRecord -CheckpointDir $cp -Label 'x' -Commit ('c' * 40) -FileCount 0 -Messages @() -Now 'n' | Out-Null
            (Remove-GenAICheckpointRecord -CheckpointDir $cp -Id 1) | Should -BeTrue
            @(Get-GenAICheckpointList -CheckpointDir $cp).Count | Should -Be 0
            (Remove-GenAICheckpointRecord -CheckpointDir $cp -Id 99) | Should -BeFalse
        }
    }
    It 'returns @() for a missing index' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            @(Get-GenAICheckpointList -CheckpointDir (Join-Path $TD 'nope')).Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.CheckpointIndex.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementations**

Create `Private/Get-GenAICheckpointPath.ps1`:

```powershell
function Get-GenAICheckpointPath {
    <# .SYNOPSIS The per-session checkpoint dir (<Root>\<safe>\checkpoints); does not create it. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SessionName, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    $safe = ConvertTo-GenAISessionSafeName -Name $SessionName
    return (Join-Path (Join-Path $Root $safe) 'checkpoints')
}
```

Create `Private/GenAICheckpointIndex.ps1`:

```powershell
function Get-GenAICheckpointIndexPath {
    <# .SYNOPSIS Path to a checkpoint dir's index.json. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir)
    return (Join-Path $CheckpointDir 'index.json')
}

function Get-GenAICheckpointList {
    <# .SYNOPSIS Read all checkpoint records (ascending Id); @() when no index exists. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir)
    $file = Get-GenAICheckpointIndexPath -CheckpointDir $CheckpointDir
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    try {
        $data = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    } catch { return @() }
    return @($data | Sort-Object { [int]$_.Id })
}

function Add-GenAICheckpointRecord {
    <# .SYNOPSIS Append a checkpoint record (Id = max+1) to index.json; returns the record. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CheckpointDir,
        [string]$Label = '',
        [Parameter(Mandatory)][string]$Commit,
        [int]$FileCount = 0,
        [object[]]$Messages = @(),
        [Parameter(Mandatory)][string]$Now
    )
    if (-not (Test-Path -LiteralPath $CheckpointDir)) { New-Item -ItemType Directory -Path $CheckpointDir -Force | Out-Null }
    $list = @(Get-GenAICheckpointList -CheckpointDir $CheckpointDir)
    $nextId = 1
    if ($list.Count -gt 0) { $nextId = (($list | ForEach-Object { [int]$_.Id }) | Measure-Object -Maximum).Maximum + 1 }
    $record = [pscustomobject]@{
        Id = $nextId; Label = $Label; Created = $Now; Commit = $Commit; FileCount = $FileCount; Messages = @($Messages)
    }
    $all = @($list) + @($record)
    Set-Content -Path (Get-GenAICheckpointIndexPath -CheckpointDir $CheckpointDir) -Value ($all | ConvertTo-Json -Depth 12) -Encoding utf8
    return $record
}

function Get-GenAICheckpointRecord {
    <# .SYNOPSIS One checkpoint record by Id, or $null. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir, [Parameter(Mandatory)][int]$Id)
    return (Get-GenAICheckpointList -CheckpointDir $CheckpointDir | Where-Object { [int]$_.Id -eq $Id } | Select-Object -First 1)
}

function Remove-GenAICheckpointRecord {
    <# .SYNOPSIS Remove a checkpoint record by Id; returns $true if one was removed. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir, [Parameter(Mandatory)][int]$Id)
    $list = @(Get-GenAICheckpointList -CheckpointDir $CheckpointDir)
    $kept = @($list | Where-Object { [int]$_.Id -ne $Id })
    if ($kept.Count -eq $list.Count) { return $false }
    Set-Content -Path (Get-GenAICheckpointIndexPath -CheckpointDir $CheckpointDir) -Value ($kept | ConvertTo-Json -Depth 12) -Encoding utf8
    return $true
}
```

> Note on `ConvertTo-Json` for a single-element array: `@($all) | ConvertTo-Json` of one object emits an object, not an array; `Get-GenAICheckpointList` wraps the parse in `@(...)`, so a single record reads back as a one-element array. The tests cover the 1- and 2-record cases.

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.CheckpointIndex.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAICheckpointPath.ps1,./Private/GenAICheckpointIndex.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors (lint each file separately if the comma-list errors).

```
git add Private/Get-GenAICheckpointPath.ps1 Private/GenAICheckpointIndex.ps1 tests/Private.CheckpointIndex.Tests.ps1
git commit -m "feat: checkpoint path + JSON index store" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Save a workspace snapshot

**Files:**
- Create: `Private/Save-GenAIWorkspaceSnapshot.ps1`
- Test: `tests/Private.WorkspaceSnapshot.Tests.ps1`

**Interfaces:**
- Consumes: `Initialize-GenAIGitRepo`, `Get-GenAIGitWorkingFile`, `Write-GenAIGitObject`, `Write-GenAIGitIndex`, `New-GenAIGitCommit` (engine).
- Produces: `Save-GenAIWorkspaceSnapshot -WorkingDir <dir> -StorePath <dir> -Message <string>` → the commit id (40-hex) in the store. Ensures the store repo exists; snapshots all non-ignored working-dir files into the store; returns the commit id. (Empty working dir → an empty-tree commit.)

- [ ] **Step 1: Write the failing test**

Create `tests/Private.WorkspaceSnapshot.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Save-GenAIWorkspaceSnapshot' {
    It 'snapshots working-dir files into the store as a commit' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'work'; $store = Join-Path $TD 'store'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $work 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), "A`n")
            [System.IO.File]::WriteAllText((Join-Path $work 'sub\b.txt'), "B`n")
            $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -Message 'snap 1'
            $commit | Should -Match '^[0-9a-f]{40}$'
            # the store holds the commit, and its tree lists both files
            $obj = Get-GenAIGitObject -RepoPath $store -Id $commit
            $obj.Type | Should -Be 'commit'
            $tree = (ConvertFrom-GenAIGitCommit -Content $obj.Content).Tree
            (@(Expand-GenAIGitTree -RepoPath $store -TreeId $tree).Path | Sort-Object) | Should -Be @('a.txt', 'sub/b.txt')
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WorkspaceSnapshot.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/Save-GenAIWorkspaceSnapshot.ps1`:

```powershell
function Save-GenAIWorkspaceSnapshot {
    <# .SYNOPSIS Snapshot the working dir's non-ignored files into the store as a commit; return its id. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$StorePath,
        [string]$Message = 'checkpoint'
    )
    if (-not (Test-Path -LiteralPath (Join-Path $StorePath '.git\HEAD'))) {
        if (-not (Test-Path -LiteralPath $StorePath)) { New-Item -ItemType Directory -Path $StorePath -Force | Out-Null }
        Initialize-GenAIGitRepo -RepoPath $StorePath
    }
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($rel in @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir)) {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $WorkingDir ($rel -replace '/', '\')))
        $id = Write-GenAIGitObject -RepoPath $StorePath -Type 'blob' -Content $bytes
        $entries.Add([pscustomobject]@{ Path = $rel; Mode = '100644'; Id = $id; Size = $bytes.Length })
    }
    Write-GenAIGitIndex -RepoPath $StorePath -Entries @($entries)
    return (New-GenAIGitCommit -RepoPath $StorePath -Message $Message -Name 'PowerGenAI' -Email 'powergenai@localhost')
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WorkspaceSnapshot.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Save-GenAIWorkspaceSnapshot.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Save-GenAIWorkspaceSnapshot.ps1 tests/Private.WorkspaceSnapshot.Tests.ps1
git commit -m "feat: save a workspace snapshot into the checkpoint store" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Restore a workspace snapshot

**Files:**
- Create: `Private/Restore-GenAIWorkspaceSnapshot.ps1`
- Test: `tests/Private.WorkspaceSnapshot.Tests.ps1` (add a Describe)

**Interfaces:**
- Consumes: `Get-GenAIGitObject`, `ConvertFrom-GenAIGitCommit`, `Expand-GenAIGitTree` (engine); `Save-GenAIWorkspaceSnapshot` (Task 2, for the round-trip test).
- Produces: `Restore-GenAIWorkspaceSnapshot -WorkingDir <dir> -StorePath <dir> -CommitId <40hex>` → `$null`. Writes every blob in the commit's tree to `<WorkingDir>\<path>` (creating directories). Additive (does not delete working-dir files absent from the snapshot).

- [ ] **Step 1: Write the failing test**

Add to `tests/Private.WorkspaceSnapshot.Tests.ps1`:

```powershell
Describe 'Restore-GenAIWorkspaceSnapshot' {
    It 'restores files from a snapshot (round-trip), overwriting changes' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'rwork'; $store = Join-Path $TD 'rstore'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $work 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), "orig-a`n")
            [System.IO.File]::WriteAllText((Join-Path $work 'sub\b.txt'), "orig-b`n")
            $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -Message 'snap'
            # clobber a.txt after the snapshot
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), 'CLOBBERED')
            Restore-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -CommitId $commit
            [System.IO.File]::ReadAllText((Join-Path $work 'a.txt')) | Should -Be "orig-a`n"
            [System.IO.File]::ReadAllText((Join-Path $work 'sub\b.txt')) | Should -Be "orig-b`n"
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WorkspaceSnapshot.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/Restore-GenAIWorkspaceSnapshot.ps1`:

```powershell
function Restore-GenAIWorkspaceSnapshot {
    <# .SYNOPSIS Write a store commit's tree back into the working dir (additive). #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$StorePath,
        [Parameter(Mandatory)][string]$CommitId
    )
    $commitObj = Get-GenAIGitObject -RepoPath $StorePath -Id $CommitId
    $tree = (ConvertFrom-GenAIGitCommit -Content $commitObj.Content).Tree
    foreach ($e in (Expand-GenAIGitTree -RepoPath $StorePath -TreeId $tree)) {
        $blob = Get-GenAIGitObject -RepoPath $StorePath -Id $e.Id
        $abs = Join-Path $WorkingDir ($e.Path -replace '/', '\')
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllBytes($abs, $blob.Content)
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WorkspaceSnapshot.Tests.ps1 -Output Detailed"`
Expected: PASS (both Describes).

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Restore-GenAIWorkspaceSnapshot.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Restore-GenAIWorkspaceSnapshot.ps1 tests/Private.WorkspaceSnapshot.Tests.ps1
git commit -m "feat: restore a workspace snapshot from the checkpoint store" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- No `git.exe` — the engine is pure PowerShell; tests build a working dir + a store on `TestDrive` and need no git.
- The working dir and store are SEPARATE: `Get-GenAIGitWorkingFile -RepoPath $WorkingDir` enumerates the source; all `Write-GenAIGitObject`/`Write-GenAIGitIndex`/`New-GenAIGitCommit` calls use `-RepoPath $StorePath`.
- `New-GenAIGitCommit` builds the tree from the store's index (which `Save` just wrote) and chains the parent from the store HEAD — successive snapshots form a commit chain in the store.
- Restore is additive by design (Plan B's `/checkpoint restore` documents this to the user). Do not delete extra files here.
- Do not touch files other than those named per task.

# Orchestrator Sub-project 1: Task Model + Durable Store — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a durable, resumable Task registry (`%APPDATA%\PowerGenAI\Tasks\<safe-name>\task.json`) with pure record/IO helpers and a `/task` dispatcher — the foundation for the orchestrator. No AI, no execution, no working-dir writes.

**Architecture:** Mirror the Sessions subsystem: pure helpers (`Get-GenAITaskPath`, `ConvertTo-GenAITaskSafeName`, `New-GenAITaskRecord`, `Save`/`Import-GenAITask`, `Get-GenAITaskList`, `Set-GenAITaskState`, `Add-GenAITaskAuditRecord`) under `Private/`, and a `/task` command (`Set-GenAITask`) under `Public/` holding the active task in `$script:genAITaskActive`.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+**; **ASCII-only** source; **UTF-8 without BOM** (don't add/strip).
- Helpers are **pure where possible**; IO touches **only the Tasks registry** (`-Root` param for tests, defaulting to `Get-GenAITaskPath`). No model calls, no execution, no writes outside the registry.
- The **`VerifyCommand` is stored as an inert string** — never run in this sub-project.
- Task record shape (exact): `@{ Name; Goal; WorkingDir; VerifyCommand; Status; Model; Provider; Role; Steps; Created; LastUsed }`. `Status` ∈ `new|active|paused|done|abandoned` (created as `new`). Step shape: `@{ Index; Description; Status; Result }`, step `Status` ∈ `pending|active|done|failed|skipped`. `Steps` starts `@()`.
- The `Public/Set-GenAITask.ps1` file **self-registers** `/task` via `Register-GenAISlashCommand` at the bottom (Type `Action`). Not `function global:` (mirrors `/session`).
- Timestamps: callers pass `(Get-Date).ToString('o')` into pure helpers (the helpers never call `Get-Date`).
- Tests: **never hit network/host/real-console**; use `-Root` → `$TestDrive`, and `Mock Read-GenAIPrompt` / `Mock Get-GenAITaskPath` for the dispatcher. Full Pester suite + lint **0 Error-severity**.
- Each task ends with a commit; subagent task commits carry **no** Co-Authored-By trailer.

## File Structure

- `Private/Get-GenAITaskPath.ps1`, `Private/ConvertTo-GenAITaskSafeName.ps1`, `Private/New-GenAITaskRecord.ps1` (Task 1)
- `Private/Save-GenAITask.ps1`, `Private/Import-GenAITask.ps1` (Task 2)
- `Private/Get-GenAITaskList.ps1` (Task 3)
- `Private/Set-GenAITaskState.ps1`, `Private/Add-GenAITaskAuditRecord.ps1` (Task 4)
- `Public/Set-GenAITask.ps1` (the `/task` dispatcher + `Switch-GenAITaskTo` + active-task var) (Task 5)
- Tests: `Private.TaskRecord.Tests.ps1` (T1), `Private.TaskStore.Tests.ps1` (T2), `Private.TaskList.Tests.ps1` (T3), `Private.TaskState.Tests.ps1` (T4), `Public.TaskDispatch.Tests.ps1` (T5)
- `CLAUDE.md` (Task 6)

---

### Task 1: Pure foundation — path, safe-name, record builder

**Files:**
- Create: `Private/Get-GenAITaskPath.ps1`, `Private/ConvertTo-GenAITaskSafeName.ps1`, `Private/New-GenAITaskRecord.ps1`
- Test: `tests/Private.TaskRecord.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAITaskPath` → string dir; `ConvertTo-GenAITaskSafeName -Name <s>` → safe string (empty → `'task'`); `New-GenAITaskRecord -Name -Goal -WorkingDir [-VerifyCommand] [-Model] [-Provider] [-Role] -Now` → the Task hashtable (`Status='new'`, `Steps=@()`).

- [ ] **Step 1: Write the failing tests**

Create `tests/Private.TaskRecord.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITaskPath' {
    It 'points at PowerGenAI\Tasks' {
        InModuleScope PowerGenAI { (Get-GenAITaskPath) | Should -Match 'PowerGenAI[\\/]Tasks$' }
    }
}
Describe 'ConvertTo-GenAITaskSafeName' {
    It 'sanitizes unsafe characters to dashes and collapses runs' {
        InModuleScope PowerGenAI { (ConvertTo-GenAITaskSafeName -Name 'a/b: c') | Should -Be 'a-b-c' }
    }
    It 'returns task for an empty name' {
        InModuleScope PowerGenAI { (ConvertTo-GenAITaskSafeName -Name '   ') | Should -Be 'task' }
    }
}
Describe 'New-GenAITaskRecord' {
    It 'builds a new task with the documented defaults' {
        InModuleScope PowerGenAI {
            $r = New-GenAITaskRecord -Name 'demo' -Goal 'add a /foo command' -WorkingDir 'C:\work' -VerifyCommand './build.ps1 -Task Test' -Model 'm' -Now '2026-06-30T10:00:00'
            $r.Name | Should -Be 'demo'
            $r.Goal | Should -Be 'add a /foo command'
            $r.WorkingDir | Should -Be 'C:\work'
            $r.VerifyCommand | Should -Be './build.ps1 -Task Test'
            $r.Status | Should -Be 'new'
            $r.Model | Should -Be 'm'
            @($r.Steps).Count | Should -Be 0
            $r.Created | Should -Be '2026-06-30T10:00:00'
            $r.LastUsed | Should -Be '2026-06-30T10:00:00'
        }
    }
    It 'defaults VerifyCommand to empty' {
        InModuleScope PowerGenAI {
            (New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00').VerifyCommand | Should -Be ''
        }
    }
}
```

- [ ] **Step 2: Run them; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskRecord.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not defined.

- [ ] **Step 3: Create the three helpers**

`Private/Get-GenAITaskPath.ps1`:
```powershell
function Get-GenAITaskPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where task records live (%APPDATA%\PowerGenAI\Tasks).
    .DESCRIPTION
        Falls back to %USERPROFILE% then %TEMP% if APPDATA is unset. Runtime user data; not shipped state.
    .EXAMPLE
        $dir = Get-GenAITaskPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    $base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
    return (Join-Path $base 'PowerGenAI\Tasks')
}
```

`Private/ConvertTo-GenAITaskSafeName.ps1`:
```powershell
function ConvertTo-GenAITaskSafeName {
    <#
    .SYNOPSIS
        Sanitizes a task name into a folder-safe name (empty -> 'task').
    .DESCRIPTION
        Pure. Non [A-Za-z0-9_-] -> dash; collapse dash runs; trim dashes; empty -> 'task'.
    .PARAMETER Name
        The display name to sanitize.
    .EXAMPLE
        ConvertTo-GenAITaskSafeName -Name 'a/b:c'   # -> 'a-b-c'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Name = '')
    $s = ([string]$Name).Trim()
    $s = ($s -replace '[^A-Za-z0-9_-]', '-')
    $s = ($s -replace '-{2,}', '-').Trim('-')
    if ([string]::IsNullOrEmpty($s)) { return 'task' }
    return $s
}
```

`Private/New-GenAITaskRecord.ps1`:
```powershell
function New-GenAITaskRecord {
    <#
    .SYNOPSIS
        Builds a fresh task record (status 'new', empty Steps).
    .DESCRIPTION
        Pure. Returns @{ Name; Goal; WorkingDir; VerifyCommand; Status='new'; Model; Provider; Role;
        Steps=@(); Created; LastUsed }. Timestamps come from -Now so the helper stays pure.
    .PARAMETER Name
        Display name.
    .PARAMETER Goal
        The high-level objective.
    .PARAMETER WorkingDir
        Bound working directory.
    .PARAMETER VerifyCommand
        Human-fixed verify command (stored only; never run here). Optional.
    .PARAMETER Model / Provider / Role
        AI settings for later sub-projects. Optional.
    .PARAMETER Now
        ISO-8601 timestamp for Created/LastUsed.
    .EXAMPLE
        New-GenAITaskRecord -Name 'demo' -Goal 'add /foo' -WorkingDir 'C:\w' -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Goal,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [string]$VerifyCommand = '',
        [string]$Model = '',
        [string]$Provider = '',
        [string]$Role = '',
        [Parameter(Mandatory = $true)][string]$Now
    )
    @{
        Name = $Name; Goal = $Goal; WorkingDir = $WorkingDir; VerifyCommand = $VerifyCommand
        Status = 'new'; Model = $Model; Provider = $Provider; Role = $Role
        Steps = @(); Created = $Now; LastUsed = $Now
    }
}
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskRecord.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITaskPath.ps1 Private/ConvertTo-GenAITaskSafeName.ps1 Private/New-GenAITaskRecord.ps1 tests/Private.TaskRecord.Tests.ps1
git commit -m "feat: task record builder + path/safe-name helpers"
```

---

### Task 2: Persistence — Save / Import (round-trip incl. Steps)

**Files:**
- Create: `Private/Save-GenAITask.ps1`, `Private/Import-GenAITask.ps1`
- Test: `tests/Private.TaskStore.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAITaskPath`, `ConvertTo-GenAITaskSafeName`, `New-GenAITaskRecord` (Task 1).
- Produces: `Save-GenAITask -Task <hashtable> [-Root]` (writes `<Root>\<safe>\task.json`); `Import-GenAITask -Name <s> [-Root]` → task hashtable or `$null` (missing/corrupt). Round-trips the `Steps` array as `@{ Index; Description; Status; Result }` entries.

- [ ] **Step 1: Write the failing tests**

Create `tests/Private.TaskStore.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Save/Import-GenAITask' {
    It 'round-trips a task including a populated Steps array' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'T'
            $rec = New-GenAITaskRecord -Name 'My Task' -Goal 'do things' -WorkingDir 'C:\w' -VerifyCommand 'v' -Model 'm' -Now '2026-06-30T10:00:00'
            $rec.Steps = @(
                @{ Index = 0; Description = 'first'; Status = 'done'; Result = 'ok' },
                @{ Index = 1; Description = 'second'; Status = 'pending'; Result = '' }
            )
            $rec.Status = 'active'
            Save-GenAITask -Task $rec -Root $root
            $back = Import-GenAITask -Name 'My Task' -Root $root
            $back.Name | Should -Be 'My Task'
            $back.Goal | Should -Be 'do things'
            $back.VerifyCommand | Should -Be 'v'
            $back.Status | Should -Be 'active'
            @($back.Steps).Count | Should -Be 2
            $back.Steps[0].Index | Should -Be 0
            $back.Steps[0].Description | Should -Be 'first'
            $back.Steps[0].Status | Should -Be 'done'
            $back.Steps[1].Status | Should -Be 'pending'
        }
    }
    It 'returns null for a missing task' {
        InModuleScope PowerGenAI {
            (Import-GenAITask -Name 'nope' -Root (Join-Path $TestDrive 'none')) | Should -BeNullOrEmpty
        }
    }
    It 'returns null (no throw) for a corrupt task.json' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'C'
            $dir = Join-Path $root 'bad'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'task.json') -Value '{ not json' -Encoding UTF8
            (Import-GenAITask -Name 'bad' -Root $root) | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run them; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskStore.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not defined.

- [ ] **Step 3: Create Save + Import**

`Private/Save-GenAITask.ps1`:
```powershell
function Save-GenAITask {
    <#
    .SYNOPSIS
        Writes one task record to the registry (<Root>\<safe-name>\task.json).
    .DESCRIPTION
        Creates the per-task directory under -Root (default Get-GenAITaskPath) and serializes the
        record as JSON (depth 12). The folder name is the sanitized task Name.
    .PARAMETER Task
        The record to write.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .EXAMPLE
        Save-GenAITask -Task $rec
    .NOTES
        PowerShell 7.6+. Private (not exported). Touches the tasks registry only.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user task record; not destructive system state.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Task,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
    $safe = ConvertTo-GenAITaskSafeName -Name ([string]$Task.Name)
    $dir = Join-Path $Root $safe
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Task | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $dir 'task.json') -Encoding UTF8
}
```

`Private/Import-GenAITask.ps1`:
```powershell
function Import-GenAITask {
    <#
    .SYNOPSIS
        Loads one task record from the registry, or $null if missing/corrupt.
    .DESCRIPTION
        Reads <Root>\<safe-name>\task.json, normalizes fields and the Steps array, and returns the
        record. Returns $null (no throw) when the file is absent or unparsable.
    .PARAMETER Name
        Task display name (sanitized to find the folder).
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .EXAMPLE
        Import-GenAITask -Name 'My Task'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
    $safe = ConvertTo-GenAITaskSafeName -Name $Name
    $file = Join-Path (Join-Path $Root $safe) 'task.json'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { $obj = (Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop) } catch { return $null }
    if (-not $obj) { return $null }
    $steps = @(foreach ($s in @($obj.Steps)) {
        @{ Index = [int]$s.Index; Description = [string]$s.Description; Status = [string]$s.Status; Result = [string]$s.Result }
    })
    @{
        Name = [string]$obj.Name; Goal = [string]$obj.Goal; WorkingDir = [string]$obj.WorkingDir
        VerifyCommand = [string]$obj.VerifyCommand; Status = [string]$obj.Status
        Model = [string]$obj.Model; Provider = [string]$obj.Provider; Role = [string]$obj.Role
        Steps = $steps; Created = [string]$obj.Created; LastUsed = [string]$obj.LastUsed
    }
}
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskStore.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Private/Save-GenAITask.ps1 Private/Import-GenAITask.ps1 tests/Private.TaskStore.Tests.ps1
git commit -m "feat: task persistence (save/import round-trip incl. steps)"
```

---

### Task 3: Listing — Get-GenAITaskList

**Files:**
- Create: `Private/Get-GenAITaskList.ps1`
- Test: `tests/Private.TaskList.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAITaskPath`, `Import-GenAITask` (Tasks 1-2).
- Produces: `Get-GenAITaskList [-Root]` → array of task records, sorted **active-status first, then LastUsed desc**; `@()` when none; skips corrupt; bad/missing LastUsed sorts to the bottom without throwing.

- [ ] **Step 1: Write the failing tests**

Create `tests/Private.TaskList.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITaskList' {
    It 'returns empty when there are no tasks' {
        InModuleScope PowerGenAI { @(Get-GenAITaskList -Root (Join-Path $TestDrive 'none')).Count | Should -Be 0 }
    }
    It 'sorts active status first, then by LastUsed descending' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'L'
            $old = New-GenAITaskRecord -Name 'oldtask' -Goal 'g' -WorkingDir 'C:\a' -Now '2026-06-01T00:00:00'
            Save-GenAITask -Task $old -Root $root
            $mid = New-GenAITaskRecord -Name 'midtask' -Goal 'g' -WorkingDir 'C:\b' -Now '2026-06-10T00:00:00'
            Save-GenAITask -Task $mid -Root $root
            $act = New-GenAITaskRecord -Name 'acttask' -Goal 'g' -WorkingDir 'C:\c' -Now '2026-06-05T00:00:00'
            $act.Status = 'active'
            Save-GenAITask -Task $act -Root $root
            $list = @(Get-GenAITaskList -Root $root)
            $list[0].Name | Should -Be 'acttask'   # active status first
            $list[1].Name | Should -Be 'midtask'   # then most-recent of the rest
            $list[2].Name | Should -Be 'oldtask'
        }
    }
    It 'sorts a garbage LastUsed to the bottom without throwing' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'H'
            Save-GenAITask -Task (New-GenAITaskRecord -Name 'recent' -Goal 'g' -WorkingDir 'C:\a' -Now '2026-06-15T00:00:00') -Root $root
            $bad = New-GenAITaskRecord -Name 'broken' -Goal 'g' -WorkingDir 'C:\b' -Now '2026-06-10T00:00:00'
            $bad.LastUsed = 'not-a-date'
            Save-GenAITask -Task $bad -Root $root
            $list = @(Get-GenAITaskList -Root $root)
            $list.Count | Should -Be 2
            $list[0].Name | Should -Be 'recent'
            $list[1].Name | Should -Be 'broken'
        }
    }
}
```

- [ ] **Step 2: Run them; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskList.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not defined.

- [ ] **Step 3: Create Get-GenAITaskList**

`Private/Get-GenAITaskList.ps1`:
```powershell
function Get-GenAITaskList {
    <#
    .SYNOPSIS
        Enumerates all task records, sorted active-status first then most-recently-used.
    .DESCRIPTION
        Reads each <Root>\<name>\task.json via Import-GenAITask (skipping corrupt ones) and sorts by
        (Status -eq 'active') desc, then LastUsed (parsed [datetime], missing/garbage = oldest) desc.
        -Root defaults to Get-GenAITaskPath. Never crawls outside the registry.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .EXAMPLE
        Get-GenAITaskList
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    $recs = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'task.json')) {
            $r = Import-GenAITask -Name $d.Name -Root $Root
            if ($r) { $recs.Add($r) }
        }
    }
    $sortKey = {
        $v = [string]$_.LastUsed
        try { [datetime]::Parse($v, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) }
        catch { [datetime]::MinValue }
    }
    @($recs | Sort-Object @{ Expression = { [string]$_.Status -eq 'active' }; Descending = $true }, @{ Expression = $sortKey; Descending = $true })
}
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskList.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITaskList.ps1 tests/Private.TaskList.Tests.ps1
git commit -m "feat: task listing (active-first, then LastUsed desc)"
```

---

### Task 4: Support helpers — Set-GenAITaskState + Add-GenAITaskAuditRecord

**Files:**
- Create: `Private/Set-GenAITaskState.ps1`, `Private/Add-GenAITaskAuditRecord.ps1`
- Test: `tests/Private.TaskState.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAITaskPath`, `ConvertTo-GenAITaskSafeName` (Task 1).
- Produces: `Set-GenAITaskState -Task <hashtable> [-Status <s>] [-Steps <array>] -Now <s>` → a **copy** with `LastUsed=$Now` and, when passed, updated `Status`/`Steps` (does not mutate the input). `Add-GenAITaskAuditRecord -Name <s> -Record <hashtable> [-Root]` → appends one JSON line to `<Root>\<safe>\task-audit.jsonl`; never throws.

- [ ] **Step 1: Write the failing tests**

Create `tests/Private.TaskState.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITaskState' {
    It 'bumps LastUsed and updates only the passed fields without mutating the input' {
        InModuleScope PowerGenAI {
            $t = New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00'
            $out = Set-GenAITaskState -Task $t -Status 'active' -Now '2026-06-30T11:00:00'
            $out.LastUsed | Should -Be '2026-06-30T11:00:00'
            $out.Status   | Should -Be 'active'
            $out.Name     | Should -Be 'd'
            $out.Created  | Should -Be '2026-06-30T10:00:00'
            $t.Status     | Should -Be 'new'          # input not mutated
            $t.LastUsed   | Should -Be '2026-06-30T10:00:00'
        }
    }
    It 'keeps the existing Status/Steps when they are not passed' {
        InModuleScope PowerGenAI {
            $t = New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00'
            $t.Status = 'paused'
            $out = Set-GenAITaskState -Task $t -Now '2026-06-30T12:00:00'
            $out.Status | Should -Be 'paused'
            @($out.Steps).Count | Should -Be 0
        }
    }
}
Describe 'Add-GenAITaskAuditRecord' {
    It 'appends one JSON line to the task audit log' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'A'
            Add-GenAITaskAuditRecord -Name 'demo' -Record @{ event = 'created'; user = 'me' } -Root $root
            Add-GenAITaskAuditRecord -Name 'demo' -Record @{ event = 'paused'; user = 'me' } -Root $root
            $log = Join-Path (Join-Path $root 'demo') 'task-audit.jsonl'
            @(Get-Content -LiteralPath $log).Count | Should -Be 2
            (Get-Content -LiteralPath $log)[0] | Should -Match 'created'
        }
    }
    It 'never throws on an unwritable path' {
        InModuleScope PowerGenAI {
            { Add-GenAITaskAuditRecord -Name 'x' -Record @{ a = 1 } -Root "$([char]0)bad" } | Should -Not -Throw
        }
    }
}
```

- [ ] **Step 2: Run them; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskState.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not defined.

- [ ] **Step 3: Create the two helpers**

`Private/Set-GenAITaskState.ps1`:
```powershell
function Set-GenAITaskState {
    <#
    .SYNOPSIS
        Returns a copy of a task record with LastUsed bumped and (optionally) Status/Steps updated.
    .DESCRIPTION
        Pure. Does not mutate the input. Keeps Name/Goal/WorkingDir/VerifyCommand/Model/Provider/Role/
        Created. Status and Steps change only when those parameters are supplied.
    .PARAMETER Task
        The existing record.
    .PARAMETER Status
        New status (optional).
    .PARAMETER Steps
        New steps array (optional).
    .PARAMETER Now
        ISO-8601 timestamp for LastUsed.
    .EXAMPLE
        Set-GenAITaskState -Task $t -Status 'active' -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Task,
        [string]$Status,
        [object[]]$Steps,
        [Parameter(Mandatory = $true)][string]$Now
    )
    $newStatus = if ($PSBoundParameters.ContainsKey('Status')) { [string]$Status } else { [string]$Task.Status }
    $newSteps = if ($PSBoundParameters.ContainsKey('Steps')) { @($Steps) } else { @($Task.Steps) }
    @{
        Name = [string]$Task.Name; Goal = [string]$Task.Goal; WorkingDir = [string]$Task.WorkingDir
        VerifyCommand = [string]$Task.VerifyCommand; Status = $newStatus
        Model = [string]$Task.Model; Provider = [string]$Task.Provider; Role = [string]$Task.Role
        Steps = $newSteps; Created = [string]$Task.Created; LastUsed = $Now
    }
}
```

`Private/Add-GenAITaskAuditRecord.ps1`:
```powershell
function Add-GenAITaskAuditRecord {
    <#
    .SYNOPSIS
        Append one JSON line to a task's audit log (<Root>\<safe>\task-audit.jsonl); never throws.
    .PARAMETER Name
        Task name (sanitized to find the folder).
    .PARAMETER Record
        The audit record (hashtable).
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .NOTES
        PowerShell 7.6+. Private (not exported). Audit must never abort a task command.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][hashtable]$Record,
        [string]$Root
    )
    try {
        if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
        $safe = ConvertTo-GenAITaskSafeName -Name $Name
        $dir = Join-Path $Root $safe
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path (Join-Path $dir 'task-audit.jsonl') -Value ($Record | ConvertTo-Json -Depth 6 -Compress) -Encoding utf8
    } catch {
        # Audit must never abort a task command.
    }
}
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskState.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Private/Set-GenAITaskState.ps1 Private/Add-GenAITaskAuditRecord.ps1 tests/Private.TaskState.Tests.ps1
git commit -m "feat: task state-copy helper + per-task audit log"
```

---

### Task 5: The `/task` dispatcher + active task

**Files:**
- Create: `Public/Set-GenAITask.ps1` (contains `Set-GenAITask`, `Switch-GenAITaskTo`, and the `Register-GenAISlashCommand` call)
- Test: `tests/Public.TaskDispatch.Tests.ps1`

**Interfaces:**
- Consumes: all Task helpers (Tasks 1-4); `Read-GenAIPrompt -Prompt <s>` (returns a human-typed line; falls back to `Read-Host` outside the TUI — mock it in tests); `$script:genAISessionWorkingDir`, `$script:genAIActiveModel`, `$script:genAIProvider`, `$script:genAIActiveRole` (live settings, may be unset/$null).
- Produces: `/task` slash command; the active task in `$script:genAITaskActive`; `Switch-GenAITaskTo -Task <hashtable>` (sets active + bumps LastUsed + saves).

- [ ] **Step 1: Write the failing tests**

Create `tests/Public.TaskDispatch.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITask (/task)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:taskRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAITaskPath { $script:taskRoot }
            Mock Write-Host { }
            $script:genAITaskActive = $null
            $script:genAISessionWorkingDir = $TestDrive
            $script:genAIActiveModel = 'test-model'
        }
    }
    It 'new creates, selects, and persists a task (prompting for goal/dir/verify)' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new()
            $script:pq.Enqueue('build a /foo command')   # goal
            $script:pq.Enqueue('')                        # working dir -> default
            $script:pq.Enqueue('./build.ps1 -Task Test')  # verify command
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }

            Set-GenAITask -CommandInput 'new mytask'

            $script:genAITaskActive | Should -Not -BeNullOrEmpty
            $script:genAITaskActive.Name | Should -Be 'mytask'
            $script:genAITaskActive.Goal | Should -Be 'build a /foo command'
            $script:genAITaskActive.VerifyCommand | Should -Be './build.ps1 -Task Test'
            $script:genAITaskActive.Status | Should -Be 'active'
            (Import-GenAITask -Name 'mytask' -Root $script:taskRoot) | Should -Not -BeNullOrEmpty
        }
    }
    It 'switch activates an existing task' {
        InModuleScope PowerGenAI {
            Save-GenAITask -Root $script:taskRoot -Task (New-GenAITaskRecord -Name 'other' -Goal 'g' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00')
            Set-GenAITask -CommandInput 'switch other'
            $script:genAITaskActive.Name | Should -Be 'other'
        }
    }
    It 'pause sets the active task status to paused and persists it' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new t1'
            Set-GenAITask -CommandInput 'pause'
            $script:genAITaskActive.Status | Should -Be 'paused'
            (Import-GenAITask -Name 't1' -Root $script:taskRoot).Status | Should -Be 'paused'
        }
    }
    It 'rm deletes a task after confirmation' {
        InModuleScope PowerGenAI {
            Save-GenAITask -Root $script:taskRoot -Task (New-GenAITaskRecord -Name 'gone' -Goal 'g' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00')
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'rm gone'
            (Import-GenAITask -Name 'gone' -Root $script:taskRoot) | Should -BeNullOrEmpty
        }
    }
    It 'switch to an unknown task does not change the active task' {
        InModuleScope PowerGenAI {
            Set-GenAITask -CommandInput 'switch missing'
            $script:genAITaskActive | Should -BeNullOrEmpty
        }
    }
    It 'registers the /task command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('task') | Should -BeTrue }
    }
}
```

- [ ] **Step 2: Run them; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Set-GenAITask` not defined / `/task` not registered.

- [ ] **Step 3: Create the dispatcher**

`Public/Set-GenAITask.ps1`:
```powershell
function Set-GenAITask {
    <#
    .SYNOPSIS
        Creates and manages orchestrator tasks (the /task command).
    .DESCRIPTION
        Subcommands: (none)/list, new <name>, show [name], switch <name>, pause, resume, done, abandon,
        rm <name>. Tasks persist under %APPDATA%\PowerGenAI\Tasks and bind a goal + working dir + verify
        command. The active task is $script:genAITaskActive. No AI and no execution here - the verify
        command is stored only.
    .PARAMETER CommandInput
        The subcommand and its arguments.
    .EXAMPLE
        /task new add-foo
    .NOTES
        PowerShell 7.6+. Registered as /task.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Manages per-user task records and in-memory active-task state.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $parts = ([string]$CommandInput).Trim() -split '\s+', 2
    $sub = ($parts[0]).ToLower()
    $rest = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }
    $activeName = if ($script:genAITaskActive) { [string]$script:genAITaskActive.Name } else { '' }

    switch ($sub) {
        { $_ -in @('', 'list') } {
            $list = @(Get-GenAITaskList)
            if ($list.Count -eq 0) { Write-Host "`n• No tasks yet. /task new <name> creates one.`n" -ForegroundColor Yellow; return }
            Write-Host "`nTasks:" -ForegroundColor Cyan
            foreach ($t in $list) {
                $mark = if ([string]$t.Name -eq $activeName) { '* ' } else { '  ' }
                $goal = [string]$t.Goal; if ($goal.Length -gt 50) { $goal = $goal.Substring(0, 47) + '...' }
                Write-Host ("  " + $mark + ('[' + [string]$t.Status + '] ').PadRight(12) + [string]$t.Name + "   " + $goal) -ForegroundColor Gray
            }
            Write-Host "  /task new <name> | switch <name> | show [name] | pause | resume | done | abandon | rm <name>`n" -ForegroundColor DarkGray
            return
        }
        'new' {
            $name = ($rest -split '\s+', 2)[0].Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /task new <name>`n" -ForegroundColor Yellow; return }
            if (Import-GenAITask -Name $name) { Write-Host ("`n• A task named '" + $name + "' already exists. Use /task switch " + $name + ".`n") -ForegroundColor Yellow; return }
            $goal = (Read-GenAIPrompt -Prompt 'Goal for this task').Trim()
            if ([string]::IsNullOrWhiteSpace($goal)) { Write-Host "`n• Cancelled: a goal is required.`n" -ForegroundColor Yellow; return }
            $dirDefault = if ($script:genAISessionWorkingDir) { [string]$script:genAISessionWorkingDir } else { (Get-Location).Path }
            $dirIn = (Read-GenAIPrompt -Prompt ('Working dir [' + $dirDefault + ']')).Trim().Trim('"')
            $dir = if ([string]::IsNullOrWhiteSpace($dirIn)) { $dirDefault } else { $dirIn }
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Write-Host ("`n• Not a directory: " + $dir + "`n") -ForegroundColor Yellow; return }
            $verify = (Read-GenAIPrompt -Prompt 'Verify command (optional, blank to skip)').Trim()
            $now = (Get-Date).ToString('o')
            $model = if ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
            $role = [string]$(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name })
            $prov = [string]$(if ($script:genAIProvider) { $script:genAIProvider.Name })
            $rec = New-GenAITaskRecord -Name $name -Goal $goal -WorkingDir ((Resolve-Path -LiteralPath $dir).Path) -VerifyCommand $verify -Model $model -Provider $prov -Role $role -Now $now
            $rec.Status = 'active'
            Switch-GenAITaskTo -Task $rec
            Add-GenAITaskAuditRecord -Name $name -Record @{ time = $now; event = 'created'; user = $env:USERNAME; goal = $goal; workingDir = $rec.WorkingDir; verify = $verify }
            Write-Host ("`n• Created and selected task '" + $name + "' (" + $rec.WorkingDir + ").`n") -ForegroundColor Cyan
            return
        }
        'switch' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /task switch <name>`n" -ForegroundColor Yellow; return }
            $target = Import-GenAITask -Name $name
            if (-not $target) { Write-Host ("`n• No task named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            Switch-GenAITaskTo -Task $target
            Write-Host ("`n• Selected task '" + $target.Name + "'.`n") -ForegroundColor Cyan
            return
        }
        'show' {
            $name = if ([string]::IsNullOrWhiteSpace($rest)) { $activeName } else { $rest.Trim('"') }
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• No active task. /task show <name> or /task new <name>.`n" -ForegroundColor Yellow; return }
            $t = Import-GenAITask -Name $name
            if (-not $t) { Write-Host ("`n• No task named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            Write-Host ("`nTask: " + [string]$t.Name + "   [" + [string]$t.Status + "]") -ForegroundColor Cyan
            Write-Host ("  Goal:    " + [string]$t.Goal) -ForegroundColor Gray
            Write-Host ("  Dir:     " + [string]$t.WorkingDir) -ForegroundColor Gray
            Write-Host ("  Verify:  " + $(if ([string]$t.VerifyCommand) { [string]$t.VerifyCommand } else { '(none)' })) -ForegroundColor Gray
            if (@($t.Steps).Count -eq 0) { Write-Host "  Steps:   (none yet)" -ForegroundColor DarkGray }
            else {
                Write-Host "  Steps:" -ForegroundColor Gray
                foreach ($s in @($t.Steps)) { Write-Host ("    " + ([string]$s.Index).PadRight(3) + "[" + [string]$s.Status + "] " + [string]$s.Description) -ForegroundColor Gray }
            }
            Write-Host ''
            return
        }
        { $_ -in @('pause', 'resume', 'done', 'abandon') } {
            if (-not $script:genAITaskActive) { Write-Host "`n• No active task.`n" -ForegroundColor Yellow; return }
            $newStatus = switch ($sub) { 'pause' { 'paused' } 'resume' { 'active' } 'done' { 'done' } 'abandon' { 'abandoned' } }
            $now = (Get-Date).ToString('o')
            $snap = Set-GenAITaskState -Task $script:genAITaskActive -Status $newStatus -Now $now
            $script:genAITaskActive = $snap
            Save-GenAITask -Task $snap
            Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = $sub; user = $env:USERNAME; status = $newStatus }
            Write-Host ("`n• Task '" + [string]$snap.Name + "' is now " + $newStatus + ".`n") -ForegroundColor Cyan
            return
        }
        'rm' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /task rm <name>`n" -ForegroundColor Yellow; return }
            $rec = Import-GenAITask -Name $name
            if (-not $rec) { Write-Host ("`n• No task named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            $ans = (Read-GenAIPrompt -Prompt ("Remove task '" + $name + "'? (y/N)")).Trim()
            if ($ans -notmatch '^(y|yes)$') { Write-Host "`n• Cancelled.`n" -ForegroundColor DarkGray; return }
            $dir = Join-Path (Get-GenAITaskPath) (ConvertTo-GenAITaskSafeName -Name $name)
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
            if ($activeName -eq [string]$rec.Name) { $script:genAITaskActive = $null }
            Write-Host ("`n• Removed task '" + $name + "'.`n") -ForegroundColor Cyan
            return
        }
        default { Write-Host ("`n• Unknown /task subcommand '" + $sub + "'. Usage: /task [list|new|switch|show|pause|resume|done|abandon|rm]`n") -ForegroundColor Yellow; return }
    }
}

function Switch-GenAITaskTo {
    <#
    .SYNOPSIS
        Makes the given task record the active task ($script:genAITaskActive); bumps LastUsed; saves.
    .PARAMETER Task
        The target task record.
    .EXAMPLE
        Switch-GenAITaskTo -Task $rec
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Does NOT change the host cwd or the active session.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets in-memory active-task state.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $Task.LastUsed = (Get-Date).ToString('o')
    $script:genAITaskActive = $Task
    Save-GenAITask -Task $Task
}

Register-GenAISlashCommand -Name 'task' -Description 'Manage orchestrator tasks (/task list|new|switch|show|pause|resume|done|abandon|rm)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAITask -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Public/Set-GenAITask.ps1 tests/Public.TaskDispatch.Tests.ps1
git commit -m "feat: /task dispatcher (new/list/show/switch/pause/resume/done/abandon/rm) + active task"
```

---

### Task 6: Doc note + full suite + lint

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: Note the task store in CLAUDE.md**

In `CLAUDE.md`, in the `Public/` / commands area (near the sessions/`/session` description), add one terse bullet/sentence: a new `/task` command + the Tasks registry (`%APPDATA%\PowerGenAI\Tasks\<safe-name>\task.json` + `task-audit.jsonl`) — the durable, resumable Task model (goal + working dir + verify command + ordered steps + status) that is **sub-project 1 of the orchestrator roadmap**; note it is pure data/CRUD (no AI, no execution; the verify command is stored, not run). Match the file's dense style. Do not edit `docs/superpowers/**`.

- [ ] **Step 2: Full suite**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Test"`
Expected: 0 failures (baseline + the new TaskRecord/TaskStore/TaskList/TaskState/TaskDispatch cases).

- [ ] **Step 3: Lint**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Lint"`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable).

- [ ] **Step 4: Commit**

```bash
git add CLAUDE.md
git commit -m "docs: note the /task store (orchestrator sub-project 1)"
```

---

## Self-Review

**1. Spec coverage:**
- Task record shape (`Name; Goal; WorkingDir; VerifyCommand; Status; Model; Provider; Role; Steps; Created; LastUsed`) + Step shape → Task 1 (`New-GenAITaskRecord`) + Task 2 (round-trip). ✅
- On-disk `%APPDATA%\PowerGenAI\Tasks\<safe>\task.json` + `task-audit.jsonl` → Tasks 1/2/4. ✅
- Helpers (path, safe-name, record, save/import, list, state, audit) → Tasks 1-4. ✅
- `/task` dispatcher (new/list/show/switch/pause/resume/done/abandon/rm) + active task + Register → Task 5. ✅
- IL5-safe (pure data + registry IO; verify command stored, never run) → enforced throughout; no execution code anywhere. ✅
- Sorting active-first then LastUsed desc → Task 3. ✅
- Testing with `-Root`/`TestDrive` + mocked `Read-GenAIPrompt`/`Get-GenAITaskPath` → every task. ✅
- Docs + full suite + lint → Task 6. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Every code step shows complete function bodies; every test step is runnable. The CLAUDE.md step is prose (surrounding text varies) but names the exact command + paths + content.

**3. Type/name consistency:** Function names identical across tasks (`Get-GenAITaskPath`, `ConvertTo-GenAITaskSafeName`, `New-GenAITaskRecord`, `Save-GenAITask`, `Import-GenAITask`, `Get-GenAITaskList`, `Set-GenAITaskState`, `Add-GenAITaskAuditRecord`, `Set-GenAITask`, `Switch-GenAITaskTo`). Record keys consistent (`New-GenAITaskRecord` builds them, `Import-GenAITask` rebuilds the same set, `Set-GenAITaskState` preserves them, the dispatcher reads `Name/Goal/WorkingDir/VerifyCommand/Status/Steps`). `$script:genAITaskActive` used identically in Task 5 and its tests. `Read-GenAIPrompt -Prompt` matches the real signature.

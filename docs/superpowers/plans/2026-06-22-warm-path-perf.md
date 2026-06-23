# Warm-Path Performance Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove four warm-path inefficiencies (two O(n^2) `+=` loops, a per-call color-table rebuild, a double working-tree walk per checkpoint) with no behavior change.

**Architecture:** Replace the `+=` accumulators in `Limit-GenAIHistory` and `Import-GenAISession` with single-allocation builders; lazily cache the immutable `Get-GenAIConsoleColorTable`; add an optional `-Files` to `Save-GenAIWorkspaceSnapshot` so `New-GenAICheckpoint` walks the tree once.

**Tech Stack:** PowerShell 7.6+ (.NET 9), Pester 5, PSScriptAnalyzer.

## Global Constraints

- PowerShell 7.6+ only.
- All edits are `Private/` files + one optional parameter on a private function + tests. No new binaries; ships to IL5.
- File encoding UTF-8; **do not add or strip a BOM** (`Limit-GenAIHistory.ps1` carries a UTF-8 BOM — edit text only) and do not reformat unrelated lines.
- ASCII only in source/comments.
- Behavior must be preserved exactly. In particular, `Limit-GenAIHistory` must NOT use a leading-comma return (its caller wraps `@(...)`; a `,$x` return would double-wrap into a nested array — see the file's own CBH note); `Save-GenAIWorkspaceSnapshot` must keep returning the commit-id string (`Private.WorkspaceSnapshot.Tests.ps1` asserts `^[0-9a-f]{40}$`).
- Tests never hit the network or the real host: `TestDrive` + mocks only. The checkpoint tests use the pure-PowerShell git engine writing into a `TestDrive` store (no external `git`).
- Lint must stay at 0 Error-severity findings (`./build.ps1 -Task Lint`).
- Per-task commits: use the exact message in each task; **no Co-Authored-By trailer** on task commits.
- Run a single test file under pwsh with:
  `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<File>.Tests.ps1 -Output Detailed"`

## Spec reference

`docs/superpowers/specs/2026-06-22-warm-path-perf-design.md` (approved).

## File Structure

- **Modify** `Private/Limit-GenAIHistory.ps1` — reassembly `+=` → `[List]`.
- **Modify** `Private/Import-GenAISession.ps1` — normalize `+=` → array-capture.
- **Modify** `Private/Get-GenAIConsoleColorTable.ps1` — lazy `$script:` cache.
- **Create** `tests/Private.ConsoleColorTable.Tests.ps1`.
- **Modify** `Private/Save-GenAIWorkspaceSnapshot.ps1` — optional `-Files`.
- **Modify** `Private/New-GenAICheckpoint.ps1` — walk once, pass `-Files`.
- **Modify** `tests/Private.WorkspaceSnapshot.Tests.ps1` — `-Files` test.
- **Modify** `tests/Private.NewCheckpoint.Tests.ps1` — single-walk test.

---

### Task 1: `Limit-GenAIHistory` reassembly builder

**Files:**
- Modify: `Private/Limit-GenAIHistory.ps1` (the reassembly loop, currently lines 71-76)
- Test (run, keep green): `tests/Private.LimitGenAIHistory.Tests.ps1`

**Interfaces:** none (internal; same array return).

Behavior-preserving refactor verified by the existing suite (it covers the over-budget path's order + membership).

- [ ] **Step 1: Baseline — run the covering test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.LimitGenAIHistory.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 2: Replace the reassembly loop**

Replace (currently lines 71-76):

```powershell
    # Reassemble in original order.
    $result = @()
    for ($i = 0; $i -lt $Messages.Count; $i++) {
        if ($keep.Contains($i)) { $result += $Messages[$i] }
    }
    return $result
```

with:

```powershell
    # Reassemble in original order.
    $result = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Messages.Count; $i++) {
        if ($keep.Contains($i)) { $result.Add($Messages[$i]) }
    }
    return $result.ToArray()
```

Note: `$keep` is already a `HashSet[int]` — leave it. Do NOT add a leading comma to the return (the caller wraps `@(...)`). `Limit-GenAIHistory.ps1` has a UTF-8 BOM — change only these lines, do not re-encode.

- [ ] **Step 3: Re-run the covering test and confirm still green**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.LimitGenAIHistory.Tests.ps1 -Output Detailed"`
Expected: PASS, same counts.

- [ ] **Step 4: Commit**

```bash
git add Private/Limit-GenAIHistory.ps1
git commit -m "perf: build trimmed history with a List instead of array +="
```

---

### Task 2: `Import-GenAISession` normalize builder

**Files:**
- Modify: `Private/Import-GenAISession.ps1` (lines 28-29)
- Test (run, keep green): `tests/Private.SessionStore.Tests.ps1`

**Interfaces:** none (internal; `Messages` stays an array of `@{ role; content }`).

- [ ] **Step 1: Baseline — run the covering test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SessionStore.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 2: Replace the normalize loop**

Replace (currently lines 28-29):

```powershell
    $messages = @()
    foreach ($m in @($obj.Messages)) { $messages += @{ role = [string]$m.role; content = [string]$m.content } }
```

with:

```powershell
    $messages = @(foreach ($m in @($obj.Messages)) { @{ role = [string]$m.role; content = [string]$m.content } })
```

This preserves the array shape for 0/1/many messages and the `@($obj.Messages)` null/single-element safety.

- [ ] **Step 3: Re-run the covering test and confirm still green**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SessionStore.Tests.ps1 -Output Detailed"`
Expected: PASS, same counts.

- [ ] **Step 4: Commit**

```bash
git add Private/Import-GenAISession.ps1
git commit -m "perf: normalize session messages with array-capture instead of +="
```

---

### Task 3: `Get-GenAIConsoleColorTable` lazy cache

**Files:**
- Modify: `Private/Get-GenAIConsoleColorTable.ps1`
- Test: `tests/Private.ConsoleColorTable.Tests.ps1` (create)
- Test (run, keep green): `tests/Private.Nearest16.Tests.ps1`, `tests/Private.ThemeConsoleColor.Tests.ps1`, `tests/Private.ThemeColorMap.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAIConsoleColorTable` returns the same cached array reference on every call (was a fresh array each call). Same contents (16 `@{ Name; Rgb; Sgr }` entries).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.ConsoleColorTable.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIConsoleColorTable' {
    It 'has 16 entries with the expected names and SGR codes' {
        InModuleScope PowerGenAI {
            $t = Get-GenAIConsoleColorTable
            @($t).Count | Should -Be 16
            $t[0].Name | Should -Be 'Black'
            $t[0].Sgr  | Should -Be 30
            $t[-1].Name | Should -Be 'White'
            $t[-1].Sgr  | Should -Be 97
        }
    }

    It 'returns the same cached instance on repeated calls' {
        InModuleScope PowerGenAI {
            $a = Get-GenAIConsoleColorTable
            $b = Get-GenAIConsoleColorTable
            [System.Object]::ReferenceEquals($a, $b) | Should -BeTrue
        }
    }

    It 'still drives the nearest-16 quantizer correctly' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAINearest16 -Rgb @(10, 250, 250)).Name | Should -Be 'Cyan'
        }
    }
}
```

- [ ] **Step 2: Run it and confirm the cache test fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ConsoleColorTable.Tests.ps1 -Output Detailed"`
Expected: the "16 entries" and "nearest-16" cases PASS; the "same cached instance" case FAILS (current code returns a fresh array each call, so `ReferenceEquals` is `$false`).

- [ ] **Step 3: Add the lazy cache**

Replace the body of `Get-GenAIConsoleColorTable` (the `@( ... )` literal currently returned at lines 15-32) so it is built once into a module-scoped cache. The function becomes:

```powershell
function Get-GenAIConsoleColorTable {
    <#
    .SYNOPSIS
        The 16 ConsoleColors with their canonical RGB and 4-bit SGR code.
    .DESCRIPTION
        Pure reference table shared by the nearest-16 quantizer and the theme color-map builder.
        RGB values are the classic Windows console palette; SGR codes match the TUI's existing map.
        Built once per session and cached (callers read only); reset on /reload.
    .EXAMPLE
        Get-GenAIConsoleColorTable
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure reference data.
    #>
    [CmdletBinding()]
    param()
    if ($null -eq $script:genAIConsoleColorTable) {
        $script:genAIConsoleColorTable = @(
            @{ Name = 'Black';       Rgb = @(0,0,0);       Sgr = 30 }
            @{ Name = 'DarkBlue';    Rgb = @(0,0,128);     Sgr = 34 }
            @{ Name = 'DarkGreen';   Rgb = @(0,128,0);     Sgr = 32 }
            @{ Name = 'DarkCyan';    Rgb = @(0,128,128);   Sgr = 36 }
            @{ Name = 'DarkRed';     Rgb = @(128,0,0);     Sgr = 31 }
            @{ Name = 'DarkMagenta'; Rgb = @(128,0,128);   Sgr = 35 }
            @{ Name = 'DarkYellow';  Rgb = @(128,128,0);   Sgr = 33 }
            @{ Name = 'Gray';        Rgb = @(192,192,192); Sgr = 37 }
            @{ Name = 'DarkGray';    Rgb = @(128,128,128); Sgr = 90 }
            @{ Name = 'Blue';        Rgb = @(0,0,255);     Sgr = 94 }
            @{ Name = 'Green';       Rgb = @(0,255,0);     Sgr = 92 }
            @{ Name = 'Cyan';        Rgb = @(0,255,255);   Sgr = 96 }
            @{ Name = 'Red';         Rgb = @(255,0,0);     Sgr = 91 }
            @{ Name = 'Magenta';     Rgb = @(255,0,255);   Sgr = 95 }
            @{ Name = 'Yellow';      Rgb = @(255,255,0);   Sgr = 93 }
            @{ Name = 'White';       Rgb = @(255,255,255); Sgr = 97 }
        )
    }
    return $script:genAIConsoleColorTable
}
```

(The 16 entries are byte-for-byte the current values — only the wrapping cache changed.)

- [ ] **Step 4: Run the new test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ConsoleColorTable.Tests.ps1 -Output Detailed"`
Expected: PASS (3/3, incl. the cached-instance case now green).

- [ ] **Step 5: Confirm the dependent suites stay green**

Run:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Nearest16.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ThemeConsoleColor.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ThemeColorMap.Tests.ps1 -Output Detailed"`
Expected: PASS (they read the table; caching is transparent).

- [ ] **Step 6: Commit**

```bash
git add Private/Get-GenAIConsoleColorTable.ps1 tests/Private.ConsoleColorTable.Tests.ps1
git commit -m "perf: cache the 16-entry console color table (built once per session)"
```

---

### Task 4: Checkpoint single working-tree walk

**Files:**
- Modify: `Private/Save-GenAIWorkspaceSnapshot.ps1`
- Modify: `Private/New-GenAICheckpoint.ps1`
- Test: `tests/Private.WorkspaceSnapshot.Tests.ps1` (add a case), `tests/Private.NewCheckpoint.Tests.ps1` (add a case)

**Interfaces:**
- Produces: `Save-GenAIWorkspaceSnapshot` gains an optional `[AllowEmptyCollection()][string[]]$Files` (snapshots that list when supplied; otherwise walks via `Get-GenAIGitWorkingFile`). Return value (commit-id string) unchanged. `New-GenAICheckpoint` calls `Get-GenAIGitWorkingFile` exactly once.

- [ ] **Step 1: Write the failing tests**

Append to `tests/Private.WorkspaceSnapshot.Tests.ps1`:

```powershell
Describe 'Save-GenAIWorkspaceSnapshot -Files (no working-tree walk)' {
    It 'snapshots the supplied file list and never calls Get-GenAIGitWorkingFile' {
        InModuleScope PowerGenAI {
            $work = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            $store = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $work 'a.txt') -Value 'A' -NoNewline
            Set-Content -LiteralPath (Join-Path $work 'b.txt') -Value 'B' -NoNewline
            Mock Get-GenAIGitWorkingFile { throw 'must not walk when -Files is supplied' }
            $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -Files @('a.txt', 'b.txt')
            $commit | Should -Match '^[0-9a-f]{40}$'
            Should -Invoke Get-GenAIGitWorkingFile -Times 0 -Exactly
        }
    }
}
```

Append to `tests/Private.NewCheckpoint.Tests.ps1`:

```powershell
Describe 'New-GenAICheckpoint single working-tree walk' {
    It 'invokes Get-GenAIGitWorkingFile exactly once' {
        InModuleScope PowerGenAI {
            $work = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $work 'x.txt') -Value 'X' -NoNewline
            $cpRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAIGitWorkingFile { @('x.txt') }
            New-GenAICheckpoint -SessionName 's' -WorkingDir $work -Label 'l' -Root $cpRoot | Out-Null
            Should -Invoke Get-GenAIGitWorkingFile -Times 1 -Exactly
        }
    }
}
```

- [ ] **Step 2: Run both files and confirm the new cases fail**

Run:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WorkspaceSnapshot.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.NewCheckpoint.Tests.ps1 -Output Detailed"`
Expected: the new cases FAIL — `Save-GenAIWorkspaceSnapshot` has no `-Files` parameter yet (parameter-binding error), and `New-GenAICheckpoint` currently calls `Get-GenAIGitWorkingFile` twice (once directly, once inside the real `Save-GenAIWorkspaceSnapshot`), so `-Times 1 -Exactly` fails with an actual count of 2. (Pre-existing cases still pass.)

- [ ] **Step 3: Add the optional `-Files` to `Save-GenAIWorkspaceSnapshot`**

Replace the `param(...)` block (lines 4-8):

```powershell
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$StorePath,
        [string]$Message = 'checkpoint'
    )
```

with:

```powershell
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$StorePath,
        [string]$Message = 'checkpoint',
        [AllowEmptyCollection()][string[]]$Files
    )
```

Then replace the walk line (line 14):

```powershell
    foreach ($rel in @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir)) {
```

with:

```powershell
    $fileList = if ($PSBoundParameters.ContainsKey('Files')) { $Files } else { @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir) }
    foreach ($rel in $fileList) {
```

- [ ] **Step 4: Walk once in `New-GenAICheckpoint` and pass `-Files`**

Replace lines 13-15:

```powershell
    $fileCount = @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir).Count
    $message = if ([string]::IsNullOrWhiteSpace($Label)) { 'checkpoint' } else { $Label }
    $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $WorkingDir -StorePath $store -Message $message
```

with:

```powershell
    $files = @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir)
    $fileCount = $files.Count
    $message = if ([string]::IsNullOrWhiteSpace($Label)) { 'checkpoint' } else { $Label }
    $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $WorkingDir -StorePath $store -Message $message -Files $files
```

- [ ] **Step 5: Re-run both files and confirm green**

Run the two commands from Step 2.
Expected: PASS (the new cases now green; pre-existing cases unchanged). The `New-GenAICheckpoint` test now sees exactly one `Get-GenAIGitWorkingFile` invocation because the real `Save-GenAIWorkspaceSnapshot` uses the passed `-Files` instead of re-walking.

- [ ] **Step 6: Run the FULL suite + lint (branch-wide verification)**

Run: `./build.ps1 -Task Test`
Expected: 0 failures (baseline + the new ConsoleColorTable file's 3 cases + the two new checkpoint cases).

Run: `./build.ps1 -Task Lint`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable).

- [ ] **Step 7: Commit**

```bash
git add Private/Save-GenAIWorkspaceSnapshot.ps1 Private/New-GenAICheckpoint.ps1 tests/Private.WorkspaceSnapshot.Tests.ps1 tests/Private.NewCheckpoint.Tests.ps1
git commit -m "perf: walk the working tree once per checkpoint (Save -Files)"
```

---

## Self-Review

**1. Spec coverage:**
- `Limit-GenAIHistory` reassembly `+=` → List → Task 1. ✅
- `Import-GenAISession` normalize `+=` → array-capture → Task 2. ✅
- `Get-GenAIConsoleColorTable` lazy cache (transitively fixes Nearest16/ThemeConsoleColor) → Task 3. ✅
- Checkpoint single walk via optional `-Files` (return-shape unchanged) → Task 4. ✅
- New tests (ConsoleColorTable cache, Save `-Files`, New-GenAICheckpoint single walk) + keep existing suites green + full suite + lint → Tasks 3, 4. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Every code step has exact before/after; every test step has runnable code. ✅

**3. Type/name consistency:** `$script:genAIConsoleColorTable` named identically in code + test. `Save-GenAIWorkspaceSnapshot -Files [string[]]` produced in Task 4 Step 3 and consumed in Step 4 and the tests. `Get-GenAIGitWorkingFile` mock targets match the real callers. No leading-comma return in Task 1. ✅

## Execution Handoff

Plan complete and saved to `docs/superpowers/plans/2026-06-22-warm-path-perf.md`. Two execution options:

1. **Subagent-Driven (recommended)** — fresh subagent per task, review between tasks.
2. **Inline Execution** — execute in this session with checkpoints.

Which approach?

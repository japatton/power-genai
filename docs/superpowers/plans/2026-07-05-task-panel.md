# Live TUI Task Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a live, view-only task panel to the TUI — a mode-switched sidebar column (`Ctrl+T` task / `Ctrl+S` sessions) showing the active task's steps/statuses/progress, plus consistent 1-based step numbering.

**Architecture:** Mirror the session-sidebar trio: a pure `Get-GenAITuiTaskSnapshot` (project `$script:genAITaskActive`) → `$State.TaskPanel.Task` → a pure `Format-GenAITaskSidebar` → the existing column-split branch in `Get-GenAITuiFrame`, dispatched by a new `$State.SidebarMode`. `Ctrl+T` flips the mode; the snapshot is refreshed at the two render points so it stays live during a run. No execution, no new gates.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** UTF-8, BOM optional; **keep new files pure ASCII** (non-ASCII without a BOM trips `PSUseBOMForUnicodeEncodedFile`) — put Unicode glyphs in via `[char]0xNNNN`, never as literal bytes.
- **No execution, no new gates, no writes.** The panel is a read-only projection of existing task state. The `/task` pipeline, `/apply`, verify gates, and the task store are untouched.
- **Reuse, don't fork.** Follow `Format-GenAISessionSidebar` / `Get-GenAITuiSessionItems` patterns exactly; reuse the frame's existing split/`panel-bg`/row-diff plumbing and `Get-GenAITuiContentWidth`.
- **Pure brain, thin shell.** All logic lives in pure/unit-tested functions; the TUI native/render/loop layer stays CI-untested per `CLAUDE.md` (verified on-box). Mock `Write-Host`/`Write-GenAIOutput` is NOT needed for pure functions.
- **Glyph/color vocabulary (verbatim):** done `✓` `glyph-ok`, active `▸` `heading`, pending `•` `text`, failed `✗` `notice-warn`, skipped `–` `notice-dim`. Step numbers are **1-based** everywhere a user sees them.
- **Keep the README current** (CLAUDE.md rule): the `/task panel` addition + Ctrl+T are documented in the same branch (Task 7).
- Subagent task commits omit the Co-Authored-By trailer.

---

## File Structure

- **Create** `Private/Get-GenAITuiTaskSnapshot.ps1` — project `$script:genAITaskActive` → one render object or `$null`.
- **Create** `Private/Format-GenAITaskSidebar.ps1` — pure `Task → -Height rows`.
- **Create** `Private/Test-GenAITaskRunArg.ps1` — pure predicate: is a `/task` arg string a `run` subcommand?
- **Modify** `Private/Get-GenAITuiFrame.ps1` — dispatch the split branch on `$State.SidebarMode`.
- **Modify** `Private/Invoke-GenAITuiLoop.ps1` — state init (`SidebarMode`, `TaskPanel`), per-tick snapshot refresh, auto-switch on `/task run`, post-`task`-command refresh.
- **Modify** `Private/Convert-GenAITuiEvent.ps1` — `Ctrl+T` → `ToggleTaskPanel`.
- **Modify** `Private/Update-GenAITuiState.ps1` — handle `ToggleTaskPanel`; `SessionPanelFocus` also sets `SidebarMode='sessions'`.
- **Modify** `Private/Write-GenAIOutput.ps1` — refresh the task snapshot before its in-run render (task mode).
- **Modify** `Public/Set-GenAITask.ps1` — `/task panel` subcommand; 1-based `/task show` numbering; registration/help text.
- **Create/modify tests:** `tests/Private.TuiTaskPanel.Tests.ps1` (snapshot + formatter + run-arg predicate), extend `tests/Private.TuiFrame.Tests.ps1` or add coverage for the mode dispatch, extend `tests/Private.TuiEvent.Tests.ps1` + `tests/Private.TuiState.Tests.ps1` for Ctrl+T/reducer, extend the `/task` tests for numbering.
- **Modify** `CLAUDE.md`, `README.md` (Task 7).

---

## Task 1: `Get-GenAITuiTaskSnapshot` — project the active task

**Files:** Create `Private/Get-GenAITuiTaskSnapshot.ps1`, `tests/Private.TuiTaskPanel.Tests.ps1`.

**Interfaces:**
- Consumes: `$script:genAITaskActive` = `@{ Name; Status; Steps = @(@{ Index; Description; Status }) }` (0-based `Index`; step `Status` ∈ pending/active/done/failed/skipped) or `$null`.
- Produces: `Get-GenAITuiTaskSnapshot` → `@{ Name:[string]; Status:[string]; Done:[int]; Total:[int]; Steps = @(@{ Num:[int]; Desc:[string]; Status:[string] }) }` (`Num = Index + 1`), or `$null` when no active task.

- [ ] **Step 1: Write the failing tests** — create `tests/Private.TuiTaskPanel.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiTaskSnapshot' {
    AfterEach { InModuleScope PowerGenAI { $script:genAITaskActive = $null } }

    It 'returns $null when no task is active' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Get-GenAITuiTaskSnapshot | Should -BeNullOrEmpty
        }
    }
    It 'projects name/status/progress and 1-based step numbers' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 'refactor-auth'; Status = 'active'
                Steps = @(
                    @{ Index = 0; Description = 'add tests';   Status = 'done' }
                    @{ Index = 1; Description = 'wire config'; Status = 'active' }
                    @{ Index = 2; Description = 'update docs'; Status = 'pending' }
                    @{ Index = 3; Description = 'verify';      Status = 'skipped' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            $snap.Name | Should -Be 'refactor-auth'
            $snap.Status | Should -Be 'active'
            $snap.Total | Should -Be 4
            $snap.Done | Should -Be 2            # done + skipped
            $snap.Steps[0].Num | Should -Be 1
            $snap.Steps[1].Num | Should -Be 2
            $snap.Steps[1].Desc | Should -Be 'wire config'
            $snap.Steps[1].Status | Should -Be 'active'
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiTaskPanel.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAITuiTaskSnapshot` not recognized.

- [ ] **Step 3: Implement** — create `Private/Get-GenAITuiTaskSnapshot.ps1`:

```powershell
function Get-GenAITuiTaskSnapshot {
    <#
    .SYNOPSIS
        Projects the active task ($script:genAITaskActive) into the task-sidebar render shape, or $null.
    .DESCRIPTION
        Returns a single object @{ Name; Status; Done; Total; Steps = @(@{ Num; Desc; Status }) } where
        Num is the 1-based step number (Index + 1), Done counts done/skipped steps, and Total is the step
        count; or $null when no task is active. The task analog of Get-GenAITuiSessionItems (which returns
        a list; a task is one object with steps, so this returns one snapshot, not an array).
    .EXAMPLE
        $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot
    .NOTES
        PowerShell 7.6+. Private (not exported). IO (reads the active-task state).
    #>
    [CmdletBinding()]
    param()

    $t = $script:genAITaskActive
    if (-not $t) { return $null }
    $steps = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($s in @($t.Steps)) {
        $steps.Add(@{ Num = [int]$s.Index + 1; Desc = [string]$s.Description; Status = [string]$s.Status })
    }
    $done = @($t.Steps | Where-Object { [string]$_.Status -in @('done', 'skipped') }).Count
    return @{
        Name   = [string]$t.Name
        Status = [string]$t.Status
        Done   = [int]$done
        Total  = @($t.Steps).Count
        Steps  = $steps.ToArray()
    }
}
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command. Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiTaskSnapshot.ps1 tests/Private.TuiTaskPanel.Tests.ps1
git commit -m "feat(tui): Get-GenAITuiTaskSnapshot projects the active task for the panel"
```

---

## Task 2: `Format-GenAITaskSidebar` — pure renderer

**Files:** Create `Private/Format-GenAITaskSidebar.ps1`. Test: append to `tests/Private.TuiTaskPanel.Tests.ps1`.

**Interfaces:**
- Consumes: the Task 1 snapshot object (or `$null`).
- Produces: `Format-GenAITaskSidebar -Task <obj|$null> -Width <int> -Height <int>` → exactly `-Height` rows of `@{ Text; Color; Inverse }` (Inverse always `$false`; view-only), each `Text` padded/truncated to `-Width`.

- [ ] **Step 1: Write the failing tests** — append to `tests/Private.TuiTaskPanel.Tests.ps1`:

```powershell
Describe 'Format-GenAITaskSidebar' {
    It 'emits exactly -Height rows and a TASK title' {
        InModuleScope PowerGenAI {
            $rows = Format-GenAITaskSidebar -Task $null -Width 20 -Height 8
            @($rows).Count | Should -Be 8
            $rows[0].Text.Trim() | Should -Be 'TASK'
            $rows[0].Color | Should -Be 'header-title'
        }
    }
    It 'shows the no-active-task hint when Task is $null' {
        InModuleScope PowerGenAI {
            $rows = Format-GenAITaskSidebar -Task $null -Width 24 -Height 6
            ($rows.Text -join '|') | Should -Match 'no active task'
        }
    }
    It 'renders name, progress, and per-step glyphs (1-based)' {
        InModuleScope PowerGenAI {
            $task = @{
                Name = 'refactor'; Status = 'active'; Done = 1; Total = 3
                Steps = @(
                    @{ Num = 1; Desc = 'add tests';  Status = 'done' }
                    @{ Num = 2; Desc = 'wire cfg';   Status = 'active' }
                    @{ Num = 3; Desc = 'docs';       Status = 'pending' }
                )
            }
            $rows = Format-GenAITaskSidebar -Task $task -Width 24 -Height 10
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match 'refactor'
            $joined | Should -Match 'active . 1/3 done'      # ' · ' is [char]0x00B7
            $joined | Should -Match ([char]0x2713 + ' 1 add tests')   # ✓ done
            $joined | Should -Match ([char]0x25B8 + ' 2 wire cfg')    # ▸ active
            $joined | Should -Match ([char]0x2022 + ' 3 docs')       # • pending
            # done step is colored glyph-ok
            ($rows | Where-Object { $_.Text -match 'add tests' }).Color | Should -Be 'glyph-ok'
        }
    }
    It 'centers the window on the active step and reports +N more when steps overflow' {
        InModuleScope PowerGenAI {
            $steps = 1..10 | ForEach-Object { @{ Num = $_; Desc = "s$_"; Status = ($(if ($_ -eq 7) { 'active' } else { 'pending' })) } }
            $task = @{ Name = 't'; Status = 'active'; Done = 0; Total = 10; Steps = @($steps) }
            $rows = Format-GenAITaskSidebar -Task $task -Width 20 -Height 8   # 4 header rows -> 4 step rows region
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match ([char]0x25B8 + ' 7 s7')   # active step 7 is visible
            $joined | Should -Match '\+\d+ more'
            @($rows).Count | Should -Be 8
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiTaskPanel.Tests.ps1 -Output Detailed"`
Expected: the 4 new `Format-GenAITaskSidebar` tests FAIL (command not found).

- [ ] **Step 3: Implement** — create `Private/Format-GenAITaskSidebar.ps1`:

```powershell
function Format-GenAITaskSidebar {
    <#
    .SYNOPSIS
        Renders the active task into padded role-tagged sidebar rows (pure).
    .DESCRIPTION
        Returns exactly -Height rows, each @{ Text; Color; Inverse=$false } padded/truncated to -Width.
        Row 0 is the ' TASK' title. With a task: a name row, a 'status . done/total done' row, a
        separator, then one row per step ('<glyph> <num> <desc>'); when steps exceed the room the window
        centers on the active step and a ' +N more' row reports the remainder. A $null -Task renders a
        ' (no active task)' hint. Step glyph/color by status: done U+2713/glyph-ok, active U+25B8/heading,
        pending U+2022/text, failed U+2717/notice-warn, skipped U+2013/notice-dim. View-only (no Inverse).
    .PARAMETER Task
        The snapshot object @{ Name; Status; Done; Total; Steps=@(@{Num;Desc;Status}) } or $null.
    .PARAMETER Width
        Panel width in visible columns.
    .PARAMETER Height
        Number of rows to emit (the viewport band height).
    .EXAMPLE
        $rows = Format-GenAITaskSidebar -Task $snap -Width 28 -Height 20
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param($Task, [int]$Width = 28, [int]$Height = 10)

    $W = [Math]::Max(6, [int]$Width)
    $H = [Math]::Max(1, [int]$Height)
    $pad = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }
    $fit = { param([string]$s, [int]$n)
        if ($n -le 0) { return '' }
        if ($s.Length -gt $n) { return $s.Substring(0, [Math]::Max(0, $n - 1)) + [char]0x2026 }
        return $s
    }
    $glyph = { param([string]$st)
        switch ($st) {
            'done'    { @{ G = [char]0x2713; C = 'glyph-ok' } }
            'active'  { @{ G = [char]0x25B8; C = 'heading' } }
            'failed'  { @{ G = [char]0x2717; C = 'notice-warn' } }
            'skipped' { @{ G = [char]0x2013; C = 'notice-dim' } }
            default   { @{ G = [char]0x2022; C = 'text' } }
        }
    }
    $finish = {
        param($list)
        while ($list.Count -lt $H) { $list.Add([pscustomobject]@{ Text = (& $pad ''); Color = 'text'; Inverse = $false }) }
        if ($list.Count -gt $H) { $list = [System.Collections.Generic.List[psobject]]@($list[0..($H - 1)]) }
        return $list.ToArray()
    }

    $rows = [System.Collections.Generic.List[psobject]]::new()
    $rows.Add([pscustomobject]@{ Text = (& $pad ' TASK'); Color = 'header-title'; Inverse = $false })

    if (-not $Task) {
        $rows.Add([pscustomobject]@{ Text = (& $pad ' (no active task)'); Color = 'notice-dim'; Inverse = $false })
        return (& $finish $rows)
    }

    $rows.Add([pscustomobject]@{ Text = (& $pad (' ' + (& $fit ([string]$Task.Name) ($W - 1)))); Color = 'text'; Inverse = $false })
    $prog = ' ' + [string]$Task.Status + ' ' + [char]0x00B7 + ' ' + [string]$Task.Done + '/' + [string]$Task.Total + ' done'
    $rows.Add([pscustomobject]@{ Text = (& $pad (& $fit $prog $W)); Color = 'notice-dim'; Inverse = $false })
    $rows.Add([pscustomobject]@{ Text = (& $pad ''); Color = 'separator'; Inverse = $false })

    $steps = @($Task.Steps)
    $avail = [Math]::Max(0, $H - 4)   # step rows after title + name + progress + separator
    $activeIdx = 0
    for ($i = 0; $i -lt $steps.Count; $i++) { if ([string]$steps[$i].Status -eq 'active') { $activeIdx = $i; break } }

    if ($steps.Count -le $avail) {
        $window = @($steps); $moreCount = 0
    } else {
        $win = [Math]::Max(1, $avail - 1)   # reserve one row for '+N more'
        $winStart = [Math]::Max(0, [Math]::Min($activeIdx - [int][Math]::Floor($win / 2), $steps.Count - $win))
        $window = @($steps[$winStart..($winStart + $win - 1)])
        $moreCount = $steps.Count - $win
    }

    foreach ($s in $window) {
        $g = & $glyph ([string]$s.Status)
        $line = ' ' + [string]$g.G + ' ' + [string]$s.Num + ' ' + [string]$s.Desc
        $rows.Add([pscustomobject]@{ Text = (& $pad (& $fit $line $W)); Color = [string]$g.C; Inverse = $false })
    }
    if ($moreCount -gt 0) {
        $rows.Add([pscustomobject]@{ Text = (& $pad (' +' + $moreCount + ' more')); Color = 'notice-dim'; Inverse = $false })
    }
    return (& $finish $rows)
}
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command. Expected: PASS (all `Format-GenAITaskSidebar` tests). If the overflow test's visible-window assertion fails, confirm `$avail = H - 4` and the `$win`/`$winStart` math against the test's `Height 8` (avail 4, win 3, active index 6 → winStart clamped to 7).

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAITaskSidebar.ps1 tests/Private.TuiTaskPanel.Tests.ps1
git commit -m "feat(tui): Format-GenAITaskSidebar renders the task panel (pure)"
```

---

## Task 3: Frame dispatch + panel state

**Files:** Modify `Private/Get-GenAITuiFrame.ps1` (the split branch, ~line 42-45), `Private/Invoke-GenAITuiLoop.ps1` (state init, line 38). Test: extend `tests/Private.TuiTaskPanel.Tests.ps1`.

**Interfaces:**
- Consumes: `Format-GenAITaskSidebar` (Task 2); `$State.SidebarMode` (`'sessions'|'task'`), `$State.TaskPanel.Task`.
- Produces: the frame renders the task panel in the sidebar column when `SidebarMode -eq 'task'`.

- [ ] **Step 1: Write the failing test** — append to `tests/Private.TuiTaskPanel.Tests.ps1`:

```powershell
Describe 'Get-GenAITuiFrame task-panel dispatch' {
    It 'renders the task panel in the sidebar column when SidebarMode is task' {
        InModuleScope PowerGenAI {
            $state = Get-GenAITuiInitialStateForTest   # helper below if none exists; else build minimally
            $state.SidebarMode = 'task'
            $state.SessionPanel.Visible = $true
            $state.TaskPanel = @{ Task = @{ Name = 'zzmarker'; Status = 'active'; Done = 0; Total = 1; Steps = @(@{ Num = 1; Desc = 'only'; Status = 'active' }) } }
            $frame = Get-GenAITuiFrame -State $state
            ($frame.Rows -join "`n") | Should -Match 'zzmarker'
            ($frame.Rows -join "`n") | Should -Match 'TASK'
        }
    }
}
```

> If there is no `Get-GenAITuiInitialStateForTest` helper, build the smallest state the frame needs by copying the initializer hashtable from `Invoke-GenAITuiLoop.ps1` (Width/Height/Viewport/Header/ColorMap/SessionPanel/Autocomplete/ReverseSearch/Selection) into the test, then set `SidebarMode`/`TaskPanel`. Use a wide `Width` (e.g. 90) and `Height` 24 so `Get-GenAITuiContentWidth` splits.

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiTaskPanel.Tests.ps1 -Output Detailed"`
Expected: FAIL — the sidebar still renders sessions (no `zzmarker`), because the frame ignores `SidebarMode`.

- [ ] **Step 3a: Dispatch in the frame** — in `Private/Get-GenAITuiFrame.ps1`, replace the split-branch sidebar build (currently):

```powershell
    if ($split) {
        $sp = $State.SessionPanel
        $sideRows = @(Format-GenAISessionSidebar -Items $sp.Items -Selected ([int]$sp.Selected) -Focused ([bool]$sp.Focused) -Width $panelW -Height $viewH)
    }
```

with:

```powershell
    if ($split) {
        if ([string]$State.SidebarMode -eq 'task') {
            $task = if ($State.TaskPanel) { $State.TaskPanel.Task } else { $null }
            $sideRows = @(Format-GenAITaskSidebar -Task $task -Width $panelW -Height $viewH)
        } else {
            $sp = $State.SessionPanel
            $sideRows = @(Format-GenAISessionSidebar -Items $sp.Items -Selected ([int]$sp.Selected) -Focused ([bool]$sp.Focused) -Width $panelW -Height $viewH)
        }
    }
```

- [ ] **Step 3b: Add state fields** — in `Private/Invoke-GenAITuiLoop.ps1`, in the `$state = @{ ... }` initializer, immediately after the `SessionPanel = @{ ... }` line (line 38), add:

```powershell
        SidebarMode = 'sessions'
        TaskPanel = @{ Task = (Get-GenAITuiTaskSnapshot) }
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command. Expected: PASS. Then run the frame suite to confirm no regression:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"` → all pass (sessions mode is the default, unchanged).

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiFrame.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Private.TuiTaskPanel.Tests.ps1
git commit -m "feat(tui): frame renders the task panel when SidebarMode is task"
```

---

## Task 4: Ctrl+T event + reducer

**Files:** Modify `Private/Convert-GenAITuiEvent.ps1` (after the `$ctrl` assignment, ~line 67), `Private/Update-GenAITuiState.ps1` (near the `SessionPanelFocus` case, ~line 229). Test: extend `tests/Private.TuiEvent.Tests.ps1` and `tests/Private.TuiState.Tests.ps1`.

**Interfaces:**
- Consumes: raw key events (`VirtualKey` 84 = `T`, `Ctrl` true).
- Produces: event `@{ Type = 'ToggleTaskPanel' }`; reducer sets `SidebarMode='task'` (+ shows column, clears session focus); `SessionPanelFocus` additionally sets `SidebarMode='sessions'`.

- [ ] **Step 1: Write the failing tests**

Append to `tests/Private.TuiEvent.Tests.ps1` (inside the existing `Describe`, matching its raw-event shape — check a neighboring key test for the exact `@{ Kind='Key'; KeyDown=$true; VirtualKey=..; Ctrl=.. }` fields):

```powershell
    It 'maps Ctrl+T to ToggleTaskPanel' {
        InModuleScope PowerGenAI {
            $state = @{ SessionPanel = @{ Visible = $true; Focused = $false } }
            $raw = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 84; Ctrl = $true }
            (Convert-GenAITuiEvent -RawEvent $raw -State $state).Type | Should -Be 'ToggleTaskPanel'
        }
    }
```

Append to `tests/Private.TuiState.Tests.ps1`:

```powershell
    It 'ToggleTaskPanel shows the column in task mode and clears session focus' {
        InModuleScope PowerGenAI {
            $state = @{ SidebarMode = 'sessions'; SessionPanel = @{ Visible = $false; Focused = $true } }
            Update-GenAITuiState -State $state -Action @{ Type = 'ToggleTaskPanel' }
            $state.SidebarMode | Should -Be 'task'
            $state.SessionPanel.Visible | Should -BeTrue
            $state.SessionPanel.Focused | Should -BeFalse
        }
    }
    It 'SessionPanelFocus returns the column to sessions mode' {
        InModuleScope PowerGenAI {
            $state = @{ SidebarMode = 'task'; SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Items = @(@{ Name = 'a'; Active = $true }) } }
            Update-GenAITuiState -State $state -Action @{ Type = 'SessionPanelFocus' }
            $state.SidebarMode | Should -Be 'sessions'
            $state.SessionPanel.Focused | Should -BeTrue
        }
    }
```

> Match the actual `Update-GenAITuiState` invocation signature used by neighboring tests (it may return `$effects` and/or take `-Action`). Copy a sibling test's call shape exactly.

- [ ] **Step 2: Run them, verify they fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiEvent.Tests.ps1,./tests/Private.TuiState.Tests.ps1 -Output Detailed"`
Expected: the 3 new tests FAIL (Ctrl+T → `None`; `ToggleTaskPanel` unhandled; `SessionPanelFocus` doesn't set mode).

- [ ] **Step 3a: Map Ctrl+T** — in `Private/Convert-GenAITuiEvent.ps1`, immediately after `$ctrl = [bool]$RawEvent.Ctrl` (line 67), add (so it fires from any state, before the focused-session nav block swallows keys):

```powershell
            if ($ctrl -and $vk -eq 84) { return @{ Type = 'ToggleTaskPanel' } }   # Ctrl+T -> task view
```

- [ ] **Step 3b: Handle the reducer cases** — in `Private/Update-GenAITuiState.ps1`, add a new case (place beside `SessionBlur`):

```powershell
        'ToggleTaskPanel' {
            if ($State.SessionPanel) {
                $State.SessionPanel.Visible = $true
                $State.SessionPanel.Focused = $false
            }
            $State.SidebarMode = 'task'
        }
```

And in the existing `'SessionPanelFocus'` case, add `$State.SidebarMode = 'sessions'` as its first line inside the `if ($State.SessionPanel -and ...Visible)` block:

```powershell
        'SessionPanelFocus' {
            if ($State.SessionPanel -and [bool]$State.SessionPanel.Visible) {
                $State.SidebarMode = 'sessions'
                $State.SessionPanel.Focused = $true
                $items = @($State.SessionPanel.Items)
                $sel = 0
                for ($i = 0; $i -lt $items.Count; $i++) { if ([bool]$items[$i].Active) { $sel = $i; break } }
                $State.SessionPanel.Selected = $sel
            }
        }
```

- [ ] **Step 4: Run them, verify they pass**

Run the Step 2 command. Expected: PASS. Also run the full event+state suites to confirm no regression.

- [ ] **Step 5: Commit**

```bash
git add Private/Convert-GenAITuiEvent.ps1 Private/Update-GenAITuiState.ps1 tests/Private.TuiEvent.Tests.ps1 tests/Private.TuiState.Tests.ps1
git commit -m "feat(tui): Ctrl+T toggles the sidebar to task mode; Ctrl+S returns to sessions"
```

---

## Task 5: Live refresh + auto-switch on run

**Files:** Create `Private/Test-GenAITaskRunArg.ps1`; modify `Private/Write-GenAIOutput.ps1` (line 30), `Private/Invoke-GenAITuiLoop.ps1` (before the per-tick render ~line 91; the interactive-command branch ~line 184; the post-command refresh ~line 231). Test: extend `tests/Private.TuiTaskPanel.Tests.ps1`.

**Interfaces:**
- Consumes: `Get-GenAITuiTaskSnapshot` (Task 1); `$script:genAITuiState.SidebarMode`.
- Produces: `Test-GenAITaskRunArg -Arg <string>` → `[bool]` (true when the `/task` arg begins a `run` subcommand); the panel refreshes live during a run and auto-switches to task mode when a run starts.

- [ ] **Step 1: Write the failing test** — append to `tests/Private.TuiTaskPanel.Tests.ps1`:

```powershell
Describe 'Test-GenAITaskRunArg' {
    It 'is true for run / run all / run 3' {
        InModuleScope PowerGenAI {
            foreach ($a in @('run', 'run all', 'run 3', '  run  ')) { Test-GenAITaskRunArg -Arg $a | Should -BeTrue }
        }
    }
    It 'is false for other subcommands and blanks' {
        InModuleScope PowerGenAI {
            foreach ($a in @('', 'plan', 'show', 'runner', 'list')) { Test-GenAITaskRunArg -Arg $a | Should -BeFalse }
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiTaskPanel.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Test-GenAITaskRunArg` not recognized.

- [ ] **Step 3a: Implement the predicate** — create `Private/Test-GenAITaskRunArg.ps1`:

```powershell
function Test-GenAITaskRunArg {
    <#
    .SYNOPSIS
        True when a /task argument string begins a 'run' subcommand (run / run all / run <n>).
    .DESCRIPTION
        Used by the TUI loop to auto-switch the sidebar to task mode when a run starts. 'runner' and
        other words are not matched (word-boundary on 'run'). Pure.
    .PARAMETER Arg
        The argument string after '/task'.
    .EXAMPLE
        if (Test-GenAITaskRunArg -Arg $cmdArgs) { $state.SidebarMode = 'task' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Arg)
    return [bool]([string]$Arg -match '^\s*run(\s|$)')
}
```

- [ ] **Step 3b: Refresh live in Write-GenAIOutput** — in `Private/Write-GenAIOutput.ps1`, in the TUI branch, before the `Get-GenAITuiFrame` call (line 30), add the guarded refresh:

```powershell
    if ($script:genAITuiActive -and $script:genAITuiState) {
        foreach ($ln in $lines) { Add-GenAITuiLine -State $script:genAITuiState -Text $ln -Color $Color }
        if ([string]$script:genAITuiState.SidebarMode -eq 'task') { $script:genAITuiState.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
        $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State $script:genAITuiState)
        Show-GenAITuiLogo
    } else {
```

- [ ] **Step 3c: Refresh per tick** — in `Private/Invoke-GenAITuiLoop.ps1`, immediately before the per-tick `$frame = Get-GenAITuiFrame -State $state` (line 91), add:

```powershell
                if ([string]$state.SidebarMode -eq 'task') { $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
                $frame = Get-GenAITuiFrame -State $state
```

- [ ] **Step 3d: Auto-switch + post-command refresh** — in `Private/Invoke-GenAITuiLoop.ps1`, in the interactive-command branch, at the top of the `if (@($script:genAIInteractiveCommands) -contains $cmdName)` block (just before `try { & $cmdInfo.Action $cmdArgs }`, ~line 186), add:

```powershell
                                    if ($cmdName -eq 'task' -and (Test-GenAITaskRunArg -Arg $cmdArgs)) {
                                        $state.SidebarMode = 'task'; $state.SessionPanel.Visible = $true
                                    }
```

And extend the post-command sidebar refresh (currently the `if ($cmdName -eq 'session')` block at ~line 231) by adding a sibling:

```powershell
                                if ($cmdName -eq 'task') {
                                    if ([string]$state.SidebarMode -eq 'task') { $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
                                    $script:genAITuiForceRepaint = $true
                                }
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command → `Test-GenAITaskRunArg` tests PASS. The loop/Write-GenAIOutput edits are the CI-untested render layer (verified on-box); confirm the full suite still passes in Task 7. Sanity-check with the existing Write-GenAIOutput tests:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WriteOutput.Tests.ps1 -Output Detailed"` (if present) → still pass (non-TUI branch unchanged; the guarded refresh only runs when `$script:genAITuiState` is set, which tests don't set).

- [ ] **Step 5: Commit**

```bash
git add Private/Test-GenAITaskRunArg.ps1 Private/Write-GenAIOutput.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Private.TuiTaskPanel.Tests.ps1
git commit -m "feat(tui): live task-panel refresh + auto-switch to task mode on /task run"
```

---

## Task 6: `/task panel` command + 1-based `/task show`

**Files:** Modify `Public/Set-GenAITask.ps1` (the subcommand switch; the `/task show` step loop at line 89; the registration description). Test: extend the `/task` dispatch tests (`tests/Public.TaskDispatch.Tests.ps1`).

**Interfaces:**
- Consumes: `$script:genAITuiState.SessionPanel.Visible` / `.SidebarMode` (toggled like `/session panel`).
- Produces: `/task panel` toggles the sidebar column and sets task mode; `/task show` prints 1-based step numbers.

- [ ] **Step 1: Write the failing test** — append to `tests/Public.TaskDispatch.Tests.ps1` (match the file's existing `/task show` test setup — it stubs `$script:genAITaskActive` and mocks `Write-GenAIOutput`; copy that harness):

```powershell
    It '/task show prints 1-based step numbers' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 'demo'; Goal = 'g'; WorkingDir = '.'; Status = 'active'; VerifyCommand = ''
                Steps = @(
                    @{ Index = 0; Description = 'first';  Status = 'pending' }
                    @{ Index = 1; Description = 'second'; Status = 'pending' }
                )
            }
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }
            Set-GenAITask -CommandInput 'show'
            ($script:shown -join "`n") | Should -Match '1\s+\[pending\] first'
            ($script:shown -join "`n") | Should -Match '2\s+\[pending\] second'
            ($script:shown -join "`n") | Should -Not -Match '0\s+\[pending\] first'
        }
    }
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1 -Output Detailed"`
Expected: FAIL — `/task show` prints `0` for the first step.

- [ ] **Step 3a: 1-based numbering** — in `Public/Set-GenAITask.ps1` line 89, change the step display so the index is 1-based:

```powershell
                foreach ($s in @($t.Steps)) { Write-GenAIOutput -Text ("    " + ([string]([int]$s.Index + 1)).PadRight(3) + "[" + [string]$s.Status + "] " + [string]$s.Description) -Color 'Gray' }
```

- [ ] **Step 3b: `/task panel` subcommand** — in the `/task` subcommand `switch` in `Public/Set-GenAITask.ps1`, add a `'panel'` case (mirrors `/session panel` in `Set-GenAISession.ps1:40-50`, but emits via `Write-GenAIOutput`):

```powershell
        'panel' {
            if ($script:genAITuiState -and $script:genAITuiState.SessionPanel) {
                $script:genAITuiState.SessionPanel.Visible = -not [bool]$script:genAITuiState.SessionPanel.Visible
                if ($script:genAITuiState.SessionPanel.Visible) {
                    $script:genAITuiState.SidebarMode = 'task'
                    $script:genAITuiState.SessionPanel.Focused = $false
                }
                $script:genAITuiForceRepaint = $true
                $word = if ($script:genAITuiState.SessionPanel.Visible) { 'shown (task mode)' } else { 'hidden' }
                Write-GenAIOutput -Text ("`n• Task panel " + $word + ".`n") -Color 'Cyan'
            } else {
                Write-GenAIOutput -Text "`n• The task panel is only available in the TUI.`n" -Color 'Yellow'
            }
            return
        }
```

- [ ] **Step 3c: Registration/help text** — update the `Register-GenAISlashCommand -Name 'task'` `-Description` to include `panel`, e.g. append `|panel` to the subcommand list. Update any inline usage/`/task` help string in the file to mention `panel` (search the file for the existing subcommand-list usage string and add `panel` consistently).

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command → PASS. Then run the full `/task` suite to confirm no regression:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1,./tests/Public.TaskStep.Tests.ps1,./tests/Public.TaskRunAll.Tests.ps1,./tests/Public.TaskVerify.Tests.ps1,./tests/Public.TaskPlan.Tests.ps1 -Output Detailed"` → all pass.

- [ ] **Step 5: Commit**

```bash
git add Public/Set-GenAITask.ps1 tests/Public.TaskDispatch.Tests.ps1
git commit -m "feat(task): /task panel command + 1-based step numbering in /task show"
```

---

## Task 7: Docs + full verification

**Files:** Modify `CLAUDE.md`, `README.md`.

- [ ] **Step 1: CLAUDE.md** — in the TUI bullet (where the session sidebar is described), add one sentence: a **task panel** shares the sidebar column — `Ctrl+T` shows the active task's steps/statuses (live during `/task run`), `Ctrl+S` shows sessions; `/task panel` toggles it; renders via `Format-GenAITaskSidebar` + `Get-GenAITuiTaskSnapshot` + `$State.SidebarMode`. In the Tasks bullet, note step numbering is 1-based across the panel / `/task show` / `/task run`.

- [ ] **Step 2: README.md** — in the **Tasks — the orchestrator** section, add a line: the TUI shows a live task panel (`Ctrl+T` / `Ctrl+S` to switch the sidebar; `/task panel` to toggle). Add a `/task panel` mention to the `/task` command-reference row's subcommand list. (No config/env changes.) Note: `/task` is already documented, so the README coverage guard stays green; this is a content refresh.

- [ ] **Step 3: Full Pester suite**

Run `./build.ps1 -Task Test`. Expected: 0 failed; the count is the prior total + the new tests (Task 1: 2, Task 2: 4, Task 3: 1, Task 4: 3, Task 5: 2, Task 6: 1 = ~13 new).

- [ ] **Step 4: Lint**

Run `./build.ps1 -Task Lint`. Expected: **0 Error-severity**. If a new file trips `PSUseBOMForUnicodeEncodedFile`, a literal non-ASCII char leaked in — replace it with `[char]0xNNNN` (all glyphs must be `[char]` escapes, per Global Constraints).

- [ ] **Step 5: Commit**

```bash
git add CLAUDE.md README.md
git commit -m "docs: document the live TUI task panel (Ctrl+T / /task panel) + 1-based numbering"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** mode-switched column (Task 3 frame dispatch + Task 4 Ctrl+T/Ctrl+S) → spec §Architecture/§Switch; `Format-GenAITaskSidebar` + `Get-GenAITuiTaskSnapshot` (Tasks 1-2) → spec §Components; view-only (no Inverse/Selected/Focused on the task formatter) → spec §Behavior; panel content + glyphs + active-centered overflow + no-task hint (Task 2) → spec §Panel content; auto-switch-on-run + `/task panel` (Tasks 5-6) → spec §Switch; 1-based numbering (Task 6) → spec §Numbering; live refresh via Write-GenAIOutput + per-tick (Task 5) → spec §Data flow; read-only/no-execution (all tasks) → spec §Governance; docs (Task 7) → spec + CLAUDE.md rule. No gaps.

**Placeholder scan:** none — every code and test step is complete. The only conditional instructions ("if there is no `Get-GenAITuiInitialStateForTest` helper", "match the sibling test's call shape") are explicit fallbacks tied to verifying an existing convention, not deferred work.

**Type consistency:** the snapshot shape `@{ Name; Status; Done; Total; Steps=@(@{ Num; Desc; Status }) }` is produced in Task 1 and consumed identically by Task 2's formatter and Task 3's frame test. `SidebarMode` (`'sessions'|'task'`) and `TaskPanel.Task` are introduced in Task 3 and used consistently in Tasks 4-6. `Format-GenAITaskSidebar -Task/-Width/-Height` matches every call site. `Test-GenAITaskRunArg -Arg` matches its loop caller.

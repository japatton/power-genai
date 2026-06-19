# Session Switcher Sidebar (Sub-project B) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a persistent, keyboard-driven right-hand session sidebar to the PowerGenAI TUI that lists pinned/recent sessions and switches between them.

**Architecture:** A pure renderer (`Format-GenAISessionSidebar`) and a pure width helper (`Get-GenAITuiContentWidth`) feed the existing TUI state machine. The frame column-splits the viewport band (content + `│` + sidebar) only when the panel is visible and the terminal is ≥50 cols; otherwise output is byte-identical to today. Ctrl+S toggles panel focus; arrows/Enter/Esc drive it; Enter emits a `SwitchSession` effect the loop executes via Sub-project A's tested `Switch-GenAISessionTo`.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Modern syntax (`??`, `?.`, ternary) is welcome. New helpers live in `Private/`.
- **Pure where possible; no I/O in pure helpers.** Renderers/reducers/event-converters take values and return values. Only `Get-GenAITuiSessionItems` and the loop touch live `$script:*` state.
- **Tests never hit the network or the real host/console.** Pester 5, `InModuleScope PowerGenAI`. Mock `Get-GenAISessionList` for the items helper. The TUI native/render/loop layers are CI-untested.
- **Regression-safe default:** a TUI state built WITHOUT a `SessionPanel` key must render and behave byte-identically to today. Every new code path is guarded by `$State.SessionPanel` presence/visibility.
- **Panel defaults ON** (visible) in the live loop; `Width = 28`; auto-hide when terminal `Width < 50`; **Ctrl+S** (virtual key 83) toggles focus.
- **Reuse Sub-project A:** switching goes through `Save-GenAIActiveSession` + `Switch-GenAISessionTo` + `Import-GenAISession` — do not reimplement switch logic.
- **Lint:** `Invoke-ScriptAnalyzer -Path ./<file> -Settings ./PSScriptAnalyzerSettings.psd1` → 0 Errors.
- **One commit per task**, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
  `git add` BOTH the impl file(s) AND the test file; verify `git show --stat HEAD` lists all of them.
- Run one test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`

## File Structure

- `Private/Get-GenAITuiContentWidth.ps1` (new) — pure: viewport content width given panel state.
- `Private/Format-GenAISessionSidebar.ps1` (new) — pure: render the sidebar to `@{Text;Color;Inverse}` rows.
- `Private/Get-GenAITuiSessionItems.ps1` (new) — IO: build the sidebar item snapshot from the registry.
- `Private/Convert-GenAITuiEvent.ps1` (modify) — Ctrl+S toggle, focused-mode nav keys, mouse column clamp.
- `Private/Update-GenAITuiState.ps1` (modify) — Session* reducer cases; use content width for the wrap map.
- `Private/Get-GenAITuiFrame.ps1` (modify) — column-split viewport composition.
- `Public/Set-GenAISession.ps1` (modify) — `/session panel` subcommand.
- `Private/Invoke-GenAITuiLoop.ps1` (modify) — init `SessionPanel`, handle `SwitchSession`, refresh items after `/session`.
- Tests: `tests/Private.TuiContentWidth.Tests.ps1`, `tests/Private.SessionSidebar.Tests.ps1`, `tests/Private.TuiSessionItems.Tests.ps1`, plus additions to `tests/Private.TuiEvents.Tests.ps1`, `tests/Private.TuiState.Tests.ps1`, `tests/Private.TuiFrame.Tests.ps1`, `tests/Public.Session.Tests.ps1`.

---

### Task 1: `Get-GenAITuiContentWidth` (pure width helper)

**Files:**
- Create: `Private/Get-GenAITuiContentWidth.ps1`
- Test: `tests/Private.TuiContentWidth.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Get-GenAITuiContentWidth -State <hashtable> -> [int]` — the width available for conversation content. Equals `max(20, State.Width)` when `State.SessionPanel` is absent/not visible OR `State.Width < 50`; otherwise `max(20, State.Width) - panelWidth - 1`, where `panelWidth = State.SessionPanel.Width` (or 28 if ≤0). Used by the frame and the reducer so wrap and selection always agree.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.TuiContentWidth.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiContentWidth' {
    It 'returns full width when no SessionPanel key is present' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100 } | Should -Be 100
        }
    }
    It 'returns full width when the panel is not visible' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $false; Width = 28 } } | Should -Be 100
        }
    }
    It 'reserves panel width plus a separator column when visible and wide' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $true; Width = 28 } } | Should -Be 71
        }
    }
    It 'auto-hides (full width) below 50 columns' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 49; SessionPanel = @{ Visible = $true; Width = 28 } } | Should -Be 49
        }
    }
    It 'defaults panel width to 28 when zero/missing' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $true; Width = 0 } } | Should -Be 71
        }
    }
    It 'never returns less than 20 baseline for tiny widths' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 10 } | Should -Be 20
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiContentWidth.Tests.ps1 -Output Detailed"`
Expected: FAIL — "The term 'Get-GenAITuiContentWidth' is not recognized".

- [ ] **Step 3: Write minimal implementation**

```powershell
# Private/Get-GenAITuiContentWidth.ps1
function Get-GenAITuiContentWidth {
    <#
    .SYNOPSIS
        Returns the viewport content width, reserving columns for the session sidebar when shown.
    .DESCRIPTION
        Pure. The conversation content uses the full terminal width unless the session sidebar is
        visible and the terminal is at least 50 columns wide, in which case it reserves the panel
        width plus one separator column. Both Get-GenAITuiFrame and Update-GenAITuiState call this so
        the wrap map (rendering) and selection mapping always agree on the same content width.
    .PARAMETER State
        The TUI state hashtable (reads Width and optional SessionPanel).
    .EXAMPLE
        $cw = Get-GenAITuiContentWidth -State $state
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)

    $W = [Math]::Max(20, [int]$State.Width)
    $sp = $State.SessionPanel
    if ($sp -and [bool]$sp.Visible -and $W -ge 50) {
        $pw = [int]$sp.Width
        if ($pw -le 0) { $pw = 28 }
        return $W - $pw - 1
    }
    return $W
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiContentWidth.Tests.ps1 -Output Detailed"`
Expected: PASS (6 tests). Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAITuiContentWidth.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiContentWidth.ps1 tests/Private.TuiContentWidth.Tests.ps1
git commit -m "feat: TUI content-width helper for the session sidebar split

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 2: `Format-GenAISessionSidebar` (pure renderer)

**Files:**
- Create: `Private/Format-GenAISessionSidebar.ps1`
- Test: `tests/Private.SessionSidebar.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Format-GenAISessionSidebar -Items <array> -Selected <int> -Focused <bool> -Width <int> -Height <int> -> hashtable[]`. Returns EXACTLY `Height` rows, each `@{ Text=<string padded to Width visible chars>; Color=<role string>; Inverse=<bool> }`. Row 0 is the ` SESSIONS` title (role `header-title`). Items render in the given order (the registry already sorts pinned-first); a single blank `separator`-role row marks the pinned→recent boundary. The active item gets a leading `* `; others `  `. Names are truncated with `…` to `Width-2`. When focused, the row whose original `Items` index equals `Selected` has `Inverse=$true`. Overflow shows a `+N more` row (role `notice-dim`). Empty items list shows ` (no sessions)`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.SessionSidebar.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAISessionSidebar' {
    It 'returns exactly Height rows each padded to Width' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'alpha'; Pinned = $false; Active = $true })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 8)
            $rows.Count | Should -Be 8
            foreach ($r in $rows) { ([string]$r.Text).Length | Should -Be 20 }
        }
    }
    It 'renders a SESSIONS title row first' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionSidebar -Items @() -Selected 0 -Focused $false -Width 20 -Height 6)
            $rows[0].Text | Should -Match 'SESSIONS'
            $rows[0].Color | Should -Be 'header-title'
        }
    }
    It 'marks the active session with a leading asterisk' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'a'; Pinned = $false; Active = $false }, @{ Name = 'b'; Pinned = $false; Active = $true })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 8)
            ($rows | Where-Object { $_.Text -match '\* b' }).Count | Should -Be 1
            ($rows | Where-Object { $_.Text -match '\* a' }).Count | Should -Be 0
        }
    }
    It 'inserts one blank separator row at the pinned/recent boundary' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'p'; Pinned = $true; Active = $false }, @{ Name = 'r'; Pinned = $false; Active = $false })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 8)
            ($rows | Where-Object { $_.Color -eq 'separator' }).Count | Should -Be 1
        }
    }
    It 'sets Inverse only on the selected row and only when focused' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'a'; Pinned = $false; Active = $false }, @{ Name = 'b'; Pinned = $false; Active = $false })
            $blur = @(Format-GenAISessionSidebar -Items $items -Selected 1 -Focused $false -Width 20 -Height 8)
            ($blur | Where-Object { $_.Inverse }).Count | Should -Be 0
            $foc = @(Format-GenAISessionSidebar -Items $items -Selected 1 -Focused $true -Width 20 -Height 8)
            ($foc | Where-Object { $_.Inverse }).Count | Should -Be 1
            ($foc | Where-Object { $_.Inverse })[0].Text | Should -Match 'b'
        }
    }
    It 'truncates a long name with an ellipsis to fit the width' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'a-very-long-session-name-here'; Pinned = $false; Active = $false })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 12 -Height 6)
            ($rows | Where-Object { $_.Text -match ([char]0x2026) }).Count | Should -Be 1
        }
    }
    It 'shows a +N more row when items exceed the available rows' {
        InModuleScope PowerGenAI {
            $items = 1..10 | ForEach-Object { @{ Name = "s$_"; Pinned = $false; Active = $false } }
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 5)
            ($rows | Where-Object { $_.Text -match '\+\d+ more' }).Count | Should -Be 1
        }
    }
    It 'shows a no-sessions hint when the list is empty' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionSidebar -Items @() -Selected 0 -Focused $false -Width 20 -Height 6)
            ($rows | Where-Object { $_.Text -match 'no sessions' }).Count | Should -Be 1
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SessionSidebar.Tests.ps1 -Output Detailed"`
Expected: FAIL — "The term 'Format-GenAISessionSidebar' is not recognized".

- [ ] **Step 3: Write minimal implementation**

```powershell
# Private/Format-GenAISessionSidebar.ps1
function Format-GenAISessionSidebar {
    <#
    .SYNOPSIS
        Renders the session switcher sidebar to padded role-tagged rows.
    .DESCRIPTION
        Pure. Returns exactly -Height rows, each @{ Text; Color; Inverse } with Text padded/truncated
        to -Width visible characters. Row 0 is the ' SESSIONS' title. Items render in the given order
        (registry sorts pinned-first); a single blank separator row marks the pinned->recent boundary.
        The active item is marked '* '; names truncate with an ellipsis. When -Focused, the row whose
        original Items index equals -Selected is flagged Inverse. Overflow yields a '+N more' row; an
        empty list yields a ' (no sessions)' hint. The frame applies real colors via the color map.
    .PARAMETER Items
        Array of @{ Name; Pinned; Active } (WorkingDir is ignored here).
    .PARAMETER Selected
        Index into Items of the highlighted row (used only when Focused).
    .PARAMETER Focused
        Whether the panel currently has keyboard focus (drives the inverse-video highlight).
    .PARAMETER Width
        Sidebar width in visible columns.
    .PARAMETER Height
        Number of rows to emit (the viewport band height).
    .EXAMPLE
        $rows = Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $true -Width 28 -Height 20
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $Items,
        [int]$Selected = 0,
        [bool]$Focused = $false,
        [int]$Width = 28,
        [int]$Height = 10
    )

    $W = [Math]::Max(6, [int]$Width)
    $H = [Math]::Max(1, [int]$Height)
    $pad = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }
    $fit = { param([string]$s, [int]$n)
        if ($n -le 0) { return '' }
        if ($s.Length -gt $n) { return $s.Substring(0, [Math]::Max(0, $n - 1)) + [char]0x2026 }
        return $s
    }

    $rows = [System.Collections.Generic.List[hashtable]]::new()
    $rows.Add(@{ Text = (& $pad ' SESSIONS'); Color = 'header-title'; Inverse = $false })

    $items = @($Items)

    # Build display entries in registry order; one blank separator at the pinned->recent boundary.
    $entries = [System.Collections.Generic.List[hashtable]]::new()
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($i -gt 0 -and [bool]$items[$i - 1].Pinned -and -not [bool]$items[$i].Pinned) {
            $entries.Add(@{ Sep = $true })
        }
        $entries.Add(@{ Sep = $false; Item = $items[$i]; Index = $i })
    }

    $avail = [Math]::Max(1, $H - 1)   # rows after the title
    $shown = @($entries)
    $moreCount = 0
    if ($entries.Count -gt $avail) {
        $keep = $avail - 1            # leave one row for the '+N more' line
        if ($keep -lt 0) { $keep = 0 }
        $shown = if ($keep -gt 0) { @($entries[0..($keep - 1)]) } else { @() }
        $shownItems = @($shown | Where-Object { -not $_.Sep }).Count
        $moreCount = $items.Count - $shownItems
    }

    if ($items.Count -eq 0) {
        $rows.Add(@{ Text = (& $pad ' (no sessions)'); Color = 'notice-dim'; Inverse = $false })
    }

    foreach ($entry in $shown) {
        if ($entry.Sep) {
            $rows.Add(@{ Text = (& $pad ''); Color = 'separator'; Inverse = $false })
            continue
        }
        $it = $entry.Item
        $mark = if ([bool]$it.Active) { '* ' } else { '  ' }
        $name = & $fit ([string]$it.Name) ($W - 2)
        $inv = ($Focused -and [int]$entry.Index -eq [int]$Selected)
        $rows.Add(@{ Text = (& $pad ($mark + $name)); Color = 'text'; Inverse = $inv })
    }

    if ($moreCount -gt 0) {
        $rows.Add(@{ Text = (& $pad ('  +' + $moreCount + ' more')); Color = 'notice-dim'; Inverse = $false })
    }

    while ($rows.Count -lt $H) { $rows.Add(@{ Text = (& $pad ''); Color = 'text'; Inverse = $false }) }
    if ($rows.Count -gt $H) { $rows = [System.Collections.Generic.List[hashtable]]@($rows[0..($H - 1)]) }
    return $rows.ToArray()
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SessionSidebar.Tests.ps1 -Output Detailed"`
Expected: PASS (8 tests). Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Format-GenAISessionSidebar.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAISessionSidebar.ps1 tests/Private.SessionSidebar.Tests.ps1
git commit -m "feat: pure session-sidebar renderer

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 3: `Get-GenAITuiSessionItems` (item snapshot from the registry)

**Files:**
- Create: `Private/Get-GenAITuiSessionItems.ps1`
- Test: `tests/Private.TuiSessionItems.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAISessionList` (Sub-project A) and `$script:genAIActiveSession`.
- Produces: `Get-GenAITuiSessionItems -> hashtable[]` — one `@{ Name; WorkingDir; Pinned; Active }` per session, in `Get-GenAISessionList` order, with `Active = $true` for the record whose `Name` equals the active session's name. This is the snapshot stored in `State.SessionPanel.Items` and rendered by `Format-GenAISessionSidebar`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.TuiSessionItems.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiSessionItems' {
    It 'maps the registry list and flags the active session' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISessionList {
                @(
                    @{ Name = 'work'; WorkingDir = 'C:\work'; Pinned = $true },
                    @{ Name = 'play'; WorkingDir = 'C:\play'; Pinned = $false }
                )
            }
            $script:genAIActiveSession = @{ Name = 'play' }
            $items = @(Get-GenAITuiSessionItems)
            $items.Count | Should -Be 2
            $items[0].Name | Should -Be 'work'
            $items[0].Pinned | Should -BeTrue
            $items[0].Active | Should -BeFalse
            $items[1].Active | Should -BeTrue
        }
    }
    It 'flags nothing active when there is no active session' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISessionList { @(@{ Name = 'solo'; WorkingDir = 'C:\s'; Pinned = $false }) }
            $script:genAIActiveSession = $null
            $items = @(Get-GenAITuiSessionItems)
            ($items | Where-Object { $_.Active }).Count | Should -Be 0
        }
    }
    It 'returns an empty array when there are no sessions' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISessionList { @() }
            $script:genAIActiveSession = $null
            @(Get-GenAITuiSessionItems).Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiSessionItems.Tests.ps1 -Output Detailed"`
Expected: FAIL — "The term 'Get-GenAITuiSessionItems' is not recognized".

- [ ] **Step 3: Write minimal implementation**

```powershell
# Private/Get-GenAITuiSessionItems.ps1
function Get-GenAITuiSessionItems {
    <#
    .SYNOPSIS
        Builds the session sidebar item snapshot from the session registry.
    .DESCRIPTION
        Reads Get-GenAISessionList (sorted pinned-first, then most-recently-used) and projects each
        record into @{ Name; WorkingDir; Pinned; Active }, flagging the record whose Name matches the
        active session ($script:genAIActiveSession). The result is stored in State.SessionPanel.Items
        and rendered by Format-GenAISessionSidebar.
    .EXAMPLE
        $state.SessionPanel.Items = @(Get-GenAITuiSessionItems)
    .NOTES
        PowerShell 7.6+. Private (not exported). IO (reads the registry + active-session state).
    #>
    [CmdletBinding()]
    param()

    $activeName = if ($script:genAIActiveSession) { [string]$script:genAIActiveSession.Name } else { '' }
    $out = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($s in @(Get-GenAISessionList)) {
        $out.Add(@{
            Name       = [string]$s.Name
            WorkingDir = [string]$s.WorkingDir
            Pinned     = [bool]$s.Pinned
            Active     = ([string]$s.Name -eq $activeName)
        })
    }
    return $out.ToArray()
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiSessionItems.Tests.ps1 -Output Detailed"`
Expected: PASS (3 tests). Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAITuiSessionItems.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiSessionItems.ps1 tests/Private.TuiSessionItems.Tests.ps1
git commit -m "feat: session sidebar item snapshot helper

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 4: Event mapping — Ctrl+S focus, panel nav keys, mouse clamp

**Files:**
- Modify: `Private/Convert-GenAITuiEvent.ps1`
- Test: `tests/Private.TuiEvents.Tests.ps1` (add a `Describe` block)

**Interfaces:**
- Consumes: `Get-GenAITuiContentWidth` (Task 1), `State.SessionPanel` (`Visible`/`Focused`).
- Produces: new action types `SessionPanelFocus`, `SessionBlur`, `SessionMove {Dir}`, `SessionActivate` consumed by the reducer (Task 5). Mouse `SelectStart` now only fires when `MouseX < contentWidth`; selection `Col` is clamped to `contentWidth - 1`.

- [ ] **Step 1: Write the failing test** (append this `Describe` to `tests/Private.TuiEvents.Tests.ps1`)

```powershell
Describe 'Convert-GenAITuiEvent session panel' {
    It 'maps Ctrl+S to SessionPanelFocus when the panel is visible and unfocused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'SessionPanelFocus'
        }
    }
    It 'maps Ctrl+S to SessionBlur when already focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $true } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'SessionBlur'
        }
    }
    It 'routes arrows/Enter/Esc to Session actions only when focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $true } }
            $up = Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=38; Char=[char]0; Ctrl=$false } -State $st
            $up.Type | Should -Be 'SessionMove'; $up.Dir | Should -Be -1
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=40; Char=[char]0; Ctrl=$false } -State $st).Dir | Should -Be 1
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=13; Char=[char]13; Ctrl=$false } -State $st).Type | Should -Be 'SessionActivate'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=27; Char=[char]27; Ctrl=$false } -State $st).Type | Should -Be 'SessionBlur'
        }
    }
    It 'swallows other keys while the panel is focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $true } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=65; Char='a'; Ctrl=$false } -State $st).Type | Should -Be 'None'
        }
    }
    It 'leaves keys untouched when no SessionPanel key is present (back-compat)' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char='s'; Ctrl=$true } -State $st).Type | Should -Be 'EditorKey'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=65; Char='a'; Ctrl=$false } -State $st).Type | Should -Be 'EditorKey'
        }
    }
    It 'does not start a selection in the sidebar column and clamps Col to content width' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false; Width = 28 } }
            # content width = 100 - 28 - 1 = 71; a click at x=80 is in the sidebar -> None
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=80; MouseY=5; MouseButton=1; Moved=$false } -State $st).Type | Should -Be 'None'
            # a click at x=10 is in content -> SelectStart with Col preserved
            $a = Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=10; MouseY=5; MouseButton=1; Moved=$false } -State $st
            $a.Type | Should -Be 'SelectStart'; $a.Col | Should -Be 10
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiEvents.Tests.ps1 -Output Detailed"`
Expected: FAIL on the new `session panel` block (Ctrl+S currently returns `EditorKey`).

- [ ] **Step 3a: Add the panel-focus branch to the Key handler.** In `Private/Convert-GenAITuiEvent.ps1`, find this (lines ~58-62):

```powershell
        'Key' {
            if (-not $RawEvent.KeyDown) { return @{ Type = 'None' } }
            $vk = [int]$RawEvent.VirtualKey
            $ctrl = [bool]$RawEvent.Ctrl

            # Ctrl+R reverse-incremental-search mode owns the keystroke while active.
```

Insert the panel block between the `$ctrl = ...` line and the `# Ctrl+R ...` comment so it reads:

```powershell
        'Key' {
            if (-not $RawEvent.KeyDown) { return @{ Type = 'None' } }
            $vk = [int]$RawEvent.VirtualKey
            $ctrl = [bool]$RawEvent.Ctrl

            # Session switcher panel: when focused, it owns nav keys (and swallows the rest); when
            # only visible, Ctrl+S grabs focus. Guarded so a state without SessionPanel is unaffected.
            $sp = $State.SessionPanel
            if ($sp -and [bool]$sp.Focused) {
                if ($ctrl -and $vk -eq 83) { return @{ Type = 'SessionBlur' } }   # Ctrl+S toggles off
                switch ($vk) {
                    38 { return @{ Type = 'SessionMove'; Dir = -1 } }   # Up
                    40 { return @{ Type = 'SessionMove'; Dir = 1 } }    # Down
                    13 { return @{ Type = 'SessionActivate' } }         # Enter
                    27 { return @{ Type = 'SessionBlur' } }             # Esc
                }
                return @{ Type = 'None' }   # nav mode swallows all other keys
            }
            if ($ctrl -and $vk -eq 83 -and $sp -and [bool]$sp.Visible) { return @{ Type = 'SessionPanelFocus' } }

            # Ctrl+R reverse-incremental-search mode owns the keystroke while active.
```

- [ ] **Step 3b: Clamp selection to the content column in the Mouse handler.** In the same file, find the Mouse block (lines ~29-57). Replace it with this version (adds `$contentW` and the `inContent` guard/clamp; wheel handling unchanged):

```powershell
        'Mouse' {
            $wd = [int]$RawEvent.WheelDelta
            if ($wd -gt 0) { return @{ Type = 'ScrollUp'; Amount = 3 } }
            if ($wd -lt 0) { return @{ Type = 'ScrollDown'; Amount = 3 } }

            $H = [int]$State.Height
            $screenRow = [int]$RawEvent.MouseY + 1
            $viewTop = 4; $viewBottom = $H - 2
            $inView = ($screenRow -ge $viewTop -and $screenRow -le $viewBottom)

            # When the sidebar is visible the conversation occupies only the content columns; clamp
            # selection there so drags never bleed into the sidebar (which has no mouse role in v1).
            $contentW = Get-GenAITuiContentWidth -State $State
            $mx = [int]$RawEvent.MouseX
            $col = [Math]::Min($mx, [Math]::Max(0, $contentW - 1))

            if ($RawEvent.Moved) {
                if ($State.Selection.Dragging) {
                    return @{
                        Type = 'SelectExtend'
                        Row = ($screenRow - $viewTop)
                        Col = $col
                        EdgeUp = ($screenRow -lt $viewTop)
                        EdgeDown = ($screenRow -gt $viewBottom)
                    }
                }
                return @{ Type = 'None' }
            }
            if ([int]$RawEvent.MouseButton -eq 1) {
                if ($inView -and $mx -lt $contentW) { return @{ Type = 'SelectStart'; Row = ($screenRow - $viewTop); Col = $col } }
                return @{ Type = 'None' }
            }
            if ([int]$RawEvent.MouseButton -eq 0 -and $State.Selection.Dragging) { return @{ Type = 'SelectEnd' } }
            return @{ Type = 'None' }
        }
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiEvents.Tests.ps1 -Output Detailed"`
Expected: PASS (existing + new block). Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Convert-GenAITuiEvent.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Private/Convert-GenAITuiEvent.ps1 tests/Private.TuiEvents.Tests.ps1
git commit -m "feat: session panel focus/nav events + sidebar-aware mouse clamp

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 5: Reducer — Session* actions + content-width wrap map

**Files:**
- Modify: `Private/Update-GenAITuiState.ps1`
- Test: `tests/Private.TuiState.Tests.ps1` (add a `Describe` block)

**Interfaces:**
- Consumes: actions from Task 4; `Get-GenAITuiContentWidth` (Task 1).
- Produces: handles `SessionPanelFocus` (focus + set `Selected` to the active item's index), `SessionMove` (clamp `Selected`), `SessionActivate` (emit `@{ Type='SwitchSession'; Name }` for a non-active pick, clear focus), `SessionBlur`, `SessionPanelToggle` (flip `Visible`, clearing `Focused` when hidden). The wrap map (`$getVis`) now uses content width so selection mapping matches the rendered split.

- [ ] **Step 1: Write the failing test** (append to `tests/Private.TuiState.Tests.ps1`)

```powershell
Describe 'Update-GenAITuiState session panel' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sp = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 100; Height = 24
                NewWhileScrolled = 0; Status = ''
                Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28
                    Items = @(
                        @{ Name = 'a'; Pinned = $false; Active = $false },
                        @{ Name = 'b'; Pinned = $false; Active = $true },
                        @{ Name = 'c'; Pinned = $false; Active = $false }
                    ) }
            }
        }
    }
    It 'focus sets Focused and selects the active item' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'SessionPanelFocus' }
            $r.State.SessionPanel.Focused | Should -BeTrue
            $r.State.SessionPanel.Selected | Should -Be 1
        }
    }
    It 'move clamps within the item bounds' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true; $script:sp.SessionPanel.Selected = 0
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionMove'; Dir=-1 }).State.SessionPanel.Selected | Should -Be 0
            $script:sp.SessionPanel.Selected = 2
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionMove'; Dir=1 }).State.SessionPanel.Selected | Should -Be 2
            $script:sp.SessionPanel.Selected = 0
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionMove'; Dir=1 }).State.SessionPanel.Selected | Should -Be 1
        }
    }
    It 'activate on a non-active pick emits SwitchSession and clears focus' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true; $script:sp.SessionPanel.Selected = 2
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'SessionActivate' }
            $r.State.SessionPanel.Focused | Should -BeFalse
            @($r.Effects | Where-Object { $_.Type -eq 'SwitchSession' }).Count | Should -Be 1
            ($r.Effects | Where-Object { $_.Type -eq 'SwitchSession' })[0].Name | Should -Be 'c'
        }
    }
    It 'activate on the already-active pick emits no effect' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true; $script:sp.SessionPanel.Selected = 1
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'SessionActivate' }
            @($r.Effects | Where-Object { $_.Type -eq 'SwitchSession' }).Count | Should -Be 0
        }
    }
    It 'blur clears focus and toggle flips visibility' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionBlur' }).State.SessionPanel.Focused | Should -BeFalse
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type='SessionPanelToggle' }
            $r.State.SessionPanel.Visible | Should -BeFalse
            $r.State.SessionPanel.Focused | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiState.Tests.ps1 -Output Detailed"`
Expected: FAIL — the new actions are unhandled (no state change / no effect).

- [ ] **Step 3a: Switch the wrap-map width to content width.** In `Private/Update-GenAITuiState.ps1`, change line ~31 from:

```powershell
    $W = [Math]::Max(20, [int]$State.Width)
```
to:
```powershell
    $W = Get-GenAITuiContentWidth -State $State
```

And in the `'Resize'` case (lines ~229-235), change:

```powershell
        'Resize' {
            $State.Width = [int]$Action.Width
            $State.Height = [int]$Action.Height
            $W = [Math]::Max(20, [int]$State.Width)
            $viewH = [Math]::Max(8, [int]$State.Height) - 5
            & $clampOffset (& $getVis)
        }
```
to:
```powershell
        'Resize' {
            $State.Width = [int]$Action.Width
            $State.Height = [int]$Action.Height
            $W = Get-GenAITuiContentWidth -State $State
            $viewH = [Math]::Max(8, [int]$State.Height) - 5
            & $clampOffset (& $getVis)
        }
```

- [ ] **Step 3b: Add the Session* cases.** Insert these cases into the `switch ([string]$Action.Type)` block (e.g. immediately before the `'Resize'` case):

```powershell
        'SessionPanelFocus' {
            if ($State.SessionPanel -and [bool]$State.SessionPanel.Visible) {
                $State.SessionPanel.Focused = $true
                $items = @($State.SessionPanel.Items)
                $sel = 0
                for ($i = 0; $i -lt $items.Count; $i++) { if ([bool]$items[$i].Active) { $sel = $i; break } }
                $State.SessionPanel.Selected = $sel
            }
        }
        'SessionBlur' {
            if ($State.SessionPanel) { $State.SessionPanel.Focused = $false }
        }
        'SessionMove' {
            if ($State.SessionPanel -and [bool]$State.SessionPanel.Focused) {
                $n = @($State.SessionPanel.Items).Count
                if ($n -gt 0) {
                    $sel = [int]$State.SessionPanel.Selected + [int]$Action.Dir
                    if ($sel -lt 0) { $sel = 0 }
                    if ($sel -ge $n) { $sel = $n - 1 }
                    $State.SessionPanel.Selected = $sel
                }
            }
        }
        'SessionActivate' {
            if ($State.SessionPanel) {
                $items = @($State.SessionPanel.Items)
                $sel = [int]$State.SessionPanel.Selected
                if ($sel -ge 0 -and $sel -lt $items.Count -and -not [bool]$items[$sel].Active) {
                    $effects.Add(@{ Type = 'SwitchSession'; Name = [string]$items[$sel].Name })
                }
                $State.SessionPanel.Focused = $false
            }
        }
        'SessionPanelToggle' {
            if ($State.SessionPanel) {
                $State.SessionPanel.Visible = -not [bool]$State.SessionPanel.Visible
                if (-not [bool]$State.SessionPanel.Visible) { $State.SessionPanel.Focused = $false }
            }
        }
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiState.Tests.ps1 -Output Detailed"`
Expected: PASS (existing + new block). Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Update-GenAITuiState.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Private/Update-GenAITuiState.ps1 tests/Private.TuiState.Tests.ps1
git commit -m "feat: session panel reducer actions + content-width wrap map

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 6: Frame — column-split viewport with the sidebar

**Files:**
- Modify: `Private/Get-GenAITuiFrame.ps1`
- Test: `tests/Private.TuiFrame.Tests.ps1` (add a `Describe` block)

**Interfaces:**
- Consumes: `Get-GenAITuiContentWidth` (Task 1), `Format-GenAISessionSidebar` (Task 2), `State.SessionPanel`.
- Produces: when the panel is visible and `Width ≥ 50`, each viewport row is `content(contentW) + '│' + sidebar(panelW)` summing to `Width`; header/status/input stay full-width; total rows still exactly `Height`. When the panel is absent/hidden/narrow, output is byte-identical to today.

- [ ] **Step 1: Write the failing test** (append to `tests/Private.TuiFrame.Tests.ps1`)

```powershell
Describe 'Get-GenAITuiFrame session sidebar' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sf = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 80; Height = 12
                NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28
                    Items = @(@{ Name = 'work'; Pinned = $false; Active = $true }) }
            }
        }
    }
    It 'keeps exactly Height rows each padded to Width with the sidebar shown' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:sf
            $f.Rows.Count | Should -Be 12
            $esc = [char]27
            foreach ($r in $f.Rows) { ($r -replace "$esc\[[0-9;]*m", '').Length | Should -Be 80 }
        }
    }
    It 'renders the SESSIONS title and the session name in the viewport band' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:sf
            ($f.Rows[3..9] -join "`n") | Should -Match 'SESSIONS'
            ($f.Rows[3..9] -join "`n") | Should -Match 'work'
        }
    }
    It 'draws a separator column between content and sidebar' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:sf
            ($f.Rows[3..9] -join "`n") | Should -Match ([char]0x2502)
        }
    }
    It 'auto-hides the sidebar below 50 columns' {
        InModuleScope PowerGenAI {
            $script:sf.Width = 48
            $f = Get-GenAITuiFrame -State $script:sf
            ($f.Rows[3..9] -join "`n") | Should -Not -Match 'SESSIONS'
        }
    }
    It 'is byte-identical to today when the panel is hidden' {
        InModuleScope PowerGenAI {
            for ($i = 1; $i -le 6; $i++) { $script:sf.Lines.Add(@{ Text = "line$i"; Color = 'Gray' }) }
            $withHidden = $script:sf.Clone()
            $withHidden.SessionPanel = @{ Visible = $false; Focused = $false; Selected = 0; Width = 28; Items = @() }
            $a = Get-GenAITuiFrame -State $withHidden
            $noPanel = $script:sf.Clone(); $noPanel.Remove('SessionPanel')
            $b = Get-GenAITuiFrame -State $noPanel
            ($a.Rows -join "`n") | Should -Be ($b.Rows -join "`n")
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"`
Expected: FAIL — the sidebar block fails (no SESSIONS / no `│` in the viewport).

- [ ] **Step 3a: Compute content width, split flag, and the sidebar rows.** In `Private/Get-GenAITuiFrame.ps1`, just after the `$colorRow = {...}` definition (line ~32) and before `$rows = [System.Collections.Generic.List[string]]::new()`, add:

```powershell
    # Session sidebar column-split: when visible and wide enough, the viewport band is
    # content(contentW) + separator + sidebar(panelW). Otherwise contentW == W (no split, today's output).
    $contentW = Get-GenAITuiContentWidth -State $State
    $split = ($contentW -lt $W)
    $panelW = if ($split) { $W - $contentW - 1 } else { 0 }
    $padContent = { param([string]$t) if ($t.Length -gt $contentW) { $t.Substring(0, $contentW) } else { $t.PadRight($contentW) } }
    $sideRows = @()
    if ($split) {
        $sp = $State.SessionPanel
        $sideRows = @(Format-GenAISessionSidebar -Items $sp.Items -Selected ([int]$sp.Selected) -Focused ([bool]$sp.Focused) -Width $panelW -Height $viewH)
    }
    $sepColored = & $colorRow ([string][char]0x2502) 'separator'
    $composeRow = { param([int]$v, [string]$contentColored)
        if (-not $split) { return $contentColored }
        $side = $sideRows[$v]
        $sideColored = if ([bool]$side.Inverse) { "$e[7m" + [string]$side.Text + "$e[0m" } else { & $colorRow ([string]$side.Text) ([string]$side.Color) }
        return $contentColored + $sepColored + $sideColored
    }
```

- [ ] **Step 3b: Wrap the conversation to content width.** Change line ~60 from:

```powershell
    $vis = @(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $W)
```
to:
```powershell
    $vis = @(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $contentW)
```

- [ ] **Step 3c: Rewrite the viewport loop to build content cells then compose with the sidebar.** Replace the ENTIRE existing viewport `for ($v = 0; $v -lt $viewH; $v++) { ... }` loop (lines ~75-109) with:

```powershell
    for ($v = 0; $v -lt $viewH; $v++) {
        $idx = $startIdx + $v
        if ($idx -ge $endIdx -or $idx -ge $vis.Count) {
            $rows.Add((& $composeRow $v (& $colorRow (& $padContent '') 'Gray')))
            continue
        }
        $row = $vis[$idx]
        $plain = & $padContent ([string]$row.Text)
        if ($row.Segments) {
            $selS = -1; $selE = -1
            if ($selA) {
                $rowStart = [int]$row.CharStart; $rowEnd = $rowStart + [int]$row.Length
                $li = [int]$row.LineIndex
                $sStart = if ($li -gt $selA.Line) { $rowStart } elseif ($li -eq $selA.Line) { [Math]::Max($rowStart, [int]$selA.Char) } else { $rowEnd + 1 }
                $sEnd = if ($li -lt $selB.Line) { $rowEnd } elseif ($li -eq $selB.Line) { [Math]::Min($rowEnd, [int]$selB.Char) } else { $rowStart - 1 }
                if ($li -ge $selA.Line -and $li -le $selB.Line -and $sEnd -gt $sStart) { $selS = $sStart - $rowStart; $selE = $sEnd - $rowStart }
            }
            $contentColored = Format-GenAISegmentRow -Segments $row.Segments -Width $contentW -ColorMap $colorMap -SelStart $selS -SelEnd $selE
            $rows.Add((& $composeRow $v $contentColored))
            continue
        }
        if ($selA) {
            # Overlap of [selA..selB] with this visual row's char range on its logical line.
            $rowStart = [int]$row.CharStart; $rowEnd = $rowStart + [int]$row.Length
            $li = [int]$row.LineIndex
            $sStart = if ($li -gt $selA.Line) { $rowStart } elseif ($li -eq $selA.Line) { [Math]::Max($rowStart, [int]$selA.Char) } else { $rowEnd + 1 }
            $sEnd = if ($li -lt $selB.Line) { $rowEnd } elseif ($li -eq $selB.Line) { [Math]::Min($rowEnd, [int]$selB.Char) } else { $rowStart - 1 }
            if ($li -ge $selA.Line -and $li -le $selB.Line -and $sEnd -gt $sStart) {
                $ls = $sStart - $rowStart; $le = $sEnd - $rowStart
                $pre = $plain.Substring(0, $ls)
                $mid = $plain.Substring($ls, $le - $ls)
                $post = $plain.Substring($le)
                $code = $colorMap[[string]$row.Color]; if (-not $code) { $code = 37 }
                $rows.Add((& $composeRow $v ("$e[" + $code + 'm' + $pre + "$e[7m" + $mid + "$e[27m" + $post + "$e[0m")))
                continue
            }
        }
        $rows.Add((& $composeRow $v (& $colorRow $plain ([string]$row.Color))))
    }
```

(The status row, input row, and autocomplete-overlay sections below the loop stay unchanged. The autocomplete dropdown intentionally overwrites rows full-width via `$padRow`, so it overlays the sidebar — the documented "dropdown yields" behavior.)

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"`
Expected: PASS (existing + new block; the byte-identical regression test passes).

Run the whole TUI test group to confirm no regression:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiVisualLines.Tests.ps1 -Output Detailed"`
Expected: PASS.

Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAITuiFrame.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiFrame.ps1 tests/Private.TuiFrame.Tests.ps1
git commit -m "feat: column-split TUI viewport with the session sidebar

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 7: `/session panel` subcommand

**Files:**
- Modify: `Public/Set-GenAISession.ps1`
- Test: `tests/Public.Session.Tests.ps1` (append a `Describe` block to the existing file)

**Interfaces:**
- Consumes: `$script:genAITuiState` (the live TUI state, present only when the TUI is running), `$script:genAITuiForceRepaint`.
- Produces: a new `panel` subcommand that flips `$script:genAITuiState.SessionPanel.Visible` and requests a repaint when the TUI is live, and reports "TUI-only" otherwise.

- [ ] **Step 1: Write the failing test.** Append this `Describe` block to the existing `tests/Public.Session.Tests.ps1` (it already has the `BeforeAll` header).

```powershell
Describe 'Set-GenAISession panel subcommand' {
    It 'toggles SessionPanel.Visible and requests a repaint when the TUI is live' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ SessionPanel = @{ Visible = $true; Focused = $false } }
            $script:genAITuiForceRepaint = $false
            Set-GenAISession -CommandInput 'panel' 6>$null
            $script:genAITuiState.SessionPanel.Visible | Should -BeFalse
            $script:genAITuiForceRepaint | Should -BeTrue
            Set-GenAISession -CommandInput 'panel' 6>$null
            $script:genAITuiState.SessionPanel.Visible | Should -BeTrue
        }
    }
    It 'reports TUI-only when no live TUI state is present' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = $null
            { Set-GenAISession -CommandInput 'panel' 6>$null } | Should -Not -Throw
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Session.Tests.ps1 -Output Detailed"`
Expected: FAIL — `panel` hits the `default` branch, so `Visible` does not change.

- [ ] **Step 3: Add the `panel` case.** In `Public/Set-GenAISession.ps1`, inside the `switch ($sub)` block, add this case (e.g. directly after the `'unpin'` line ~39):

```powershell
        'panel' {
            if ($script:genAITuiState -and $script:genAITuiState.SessionPanel) {
                $script:genAITuiState.SessionPanel.Visible = -not [bool]$script:genAITuiState.SessionPanel.Visible
                $script:genAITuiForceRepaint = $true
                $word = if ($script:genAITuiState.SessionPanel.Visible) { 'shown' } else { 'hidden' }
                Write-Host ("`n• Session panel " + $word + ".`n") -ForegroundColor Cyan
            } else {
                Write-Host "`n• The session panel is only available in the TUI.`n" -ForegroundColor Yellow
            }
            return
        }
```

Also update the command registration description and the `list` footer to mention `panel`. Change the `Register-GenAISlashCommand` description (line ~201) to:

```powershell
Register-GenAISlashCommand -Name 'session' -Description 'Manage sessions/workspaces (/session list|new|switch|rename|rm|pin|panel)' -Type 'Action' -Action {
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Session.Tests.ps1 -Output Detailed"`
Expected: PASS. Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Set-GenAISession.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Public/Set-GenAISession.ps1 tests/Public.Session.Tests.ps1
git commit -m "feat: /session panel toggles the session sidebar

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 8: Loop wiring — init panel, SwitchSession effect, item refresh

**Files:**
- Modify: `Private/Invoke-GenAITuiLoop.ps1`

**Interfaces:**
- Consumes: `Get-GenAITuiSessionItems` (Task 3), `Save-GenAIActiveSession` + `Switch-GenAISessionTo` + `Import-GenAISession` (Sub-project A), the `SwitchSession` effect (Task 5).
- Produces: the live `State.SessionPanel`, the runtime that executes `SwitchSession`, and the post-`/session` item refresh. (This is thin glue over already-tested parts; the TUI loop is CI-untested by project convention, so it carries no Pester test — it is verified by a clean module import and the full suite staying green.)

- [ ] **Step 1: Initialize `SessionPanel` in the state hashtable.** In `Private/Invoke-GenAITuiLoop.ps1`, in the `$state = @{ ... }` literal (lines ~24-38), add a `SessionPanel` entry after the `ReverseSearch` line:

```powershell
        ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
        SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28; Items = @(Get-GenAITuiSessionItems) }
```

- [ ] **Step 2: Handle the `SwitchSession` effect.** In the `foreach ($fx in @($r.Effects))` switch (starts line ~142), add a `SwitchSession` arm alongside `Copy` and `SubmitLine`:

```powershell
                    'SwitchSession' {
                        $target = Import-GenAISession -Name ([string]$fx.Name)
                        if ($target) {
                            Save-GenAIActiveSession
                            Switch-GenAISessionTo -Session $target
                            $state.SessionPanel.Items = @(Get-GenAITuiSessionItems)
                            Add-GenAITuiLine -State $state -Text ("• Switched to session '" + $target.Name + "'.") -Color 'notice-info'
                        }
                        $script:genAITuiForceRepaint = $true
                    }
```

- [ ] **Step 3: Refresh the item snapshot after a `/session` command.** The `/session` command runs through the captured-Action `else` branch (lines ~223-234). Immediately AFTER the closing brace of `elseif ($script:GenAISlashCommands.ContainsKey($cmdName)) { ... }` (line ~235) and before the `else { Add-GenAITuiLine ... Unknown command ... }`, the simplest correct placement is inside the command-found block at its end. Add this just before the closing `}` of the `elseif ($script:GenAISlashCommands.ContainsKey($cmdName))` block:

```powershell
                                # A /session mutation can change the registry; refresh the sidebar snapshot.
                                if ($cmdName -eq 'session') {
                                    $state.SessionPanel.Items = @(Get-GenAITuiSessionItems)
                                    $script:genAITuiForceRepaint = $true
                                }
```

- [ ] **Step 4: Verify the module imports cleanly and the full suite is green.**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; (Get-Command Invoke-GenAITuiLoop) | Out-Null; 'ok'"`
Expected: prints `ok` with no errors.

Run the full suite:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"`
Expected: all tests pass (the new files plus every pre-existing test).

Then lint:
Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Invoke-GenAITuiLoop.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: no Error-severity findings.

- [ ] **Step 5: Commit**

```bash
git add Private/Invoke-GenAITuiLoop.ps1
git commit -m "feat: wire the session sidebar into the TUI loop

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

## Self-Review

**1. Spec coverage:**
- Visibility/focus model → Tasks 4 (events), 5 (reducer), 8 (init default-ON). ✅
- Column-split renderer (`contentW = W − panelW − 1`, viewport-band-only, auto-hide <50, mouse clamp) → Tasks 1 (width), 6 (frame), 4 (mouse clamp). ✅
- `Format-GenAISessionSidebar` pure renderer (title, pinned/recent groups, active mark, focus highlight, truncation, +N more) → Task 2. ✅
- SessionPanel state + Ctrl+S/arrows/Enter/Esc events + SwitchSession effect reusing Switch-GenAISessionTo → Tasks 4, 5, 8. ✅
- `/session panel` toggle → Task 7. ✅
- Items populated at init + refreshed on switch/`/session` mutation → Tasks 3, 8. ✅
- Regression-safe (no-panel byte-identical) → guarded in Tasks 1/4/6, asserted by the frame regression test. ✅
- Test plan (sidebar renderer, content width, events, reducer, frame incl. regression, /session panel) → Tasks 1-7. ✅
- Deploy boundary (Private + one Public + loop wiring; no network/exec) → respected. ✅

**2. Placeholder scan:** No TBD/TODO/"handle edge cases"; every code step shows complete code. ✅

**3. Type consistency:** `Get-GenAITuiContentWidth -State` returns int, used identically in frame and reducer. `Format-GenAISessionSidebar` returns `@{Text;Color;Inverse}` rows — consumed by the frame's `$composeRow` (reads `.Inverse/.Text/.Color`). `Get-GenAITuiSessionItems` emits `@{Name;WorkingDir;Pinned;Active}` — matched by the renderer (`.Name/.Pinned/.Active`) and reducer (`.Active/.Name`). Action names (`SessionPanelFocus`, `SessionBlur`, `SessionMove`+`Dir`, `SessionActivate`, `SessionPanelToggle`) and the `SwitchSession` effect (`.Name`) are spelled identically across event converter, reducer, and loop. `SessionPanel` shape (`Visible/Focused/Selected/Width/Items`) is consistent everywhere. ✅

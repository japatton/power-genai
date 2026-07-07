# CC-Polish 3: Input Box, Footer, Reply Chrome Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Claude-Code-style bottom region — a rounded-border input box that wraps input across 1–5 rows, a glanceable footer (session · model · git · task), and calmer reply/echo chrome (`❯` echo, `●` reply bullet, breathing room) — with a guaranteed classic-layout degrade on small terminals.

**Architecture:** ONE pure geometry source (`Get-GenAITuiBottomLayout` + `Get-GenAITuiInputLayout` + `Get-GenAITuiStatusRow`) drives the frame build, the mouse mapping, the reducer's scroll geometry, and every spinner row — so the variable-height bottom region can never disagree with itself. The frame gains `CursorRow`; the renderer stops hardcoding the cursor to the last row. Small terminals (`Height < 15` or `Width < 40`) take `Boxed = $false` and reproduce today's exact layout.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** New files **pure ASCII** — every glyph via `[char]`: box `0x256D ╭  0x2500 ─  0x256E ╮  0x2502 │  0x2570 ╰  0x256F ╯`, echo `0x276F ❯`, bullet `0x25CF ●`, middle dot `0x00B7 ·`. Verify 0 non-ASCII bytes in new files.
- **No execution, no AI calls, no new gates, no writes** — pure presentation/geometry.
- **The degrade path is sacred:** `Boxed = ($Height -ge 15 -and $Width -ge 40)`. When NOT boxed, the frame's bottom section, the mouse geometry, and the status row are BYTE-EQUIVALENT to today (status `H-1`, single input row `H`, no footer) — small terminals keep the proven path.
- **One geometry source:** the frame, `Convert-GenAITuiEvent`'s mouse mapping, `Update-GenAITuiState`'s scroll/viewport math, and all 13 spinner `-Row` args resolve through the new helpers. No independent `Height - 1`/`Height - 2` bottom math may survive at those sites.
- **Input wrapping is character-based** (prompt + buffer wrapped at `innerW = Width - 4`); cursor math is div/mod; the editor reducer (`Step-GenAILineEditor`) is UNTOUCHED — same Buffer/Cursor state, purely a display change.
- Existing frame/loop tests that encode the OLD bottom layout (status at `H-1`, input at `H`) may need expectation updates when the fixture is boxed-sized — update expectations only, document every one; unboxed fixtures must pass unchanged.
- Reused theme roles ONLY (`separator` borders, `input` interior, `notice-dim` footer, `user-echo` echo, `heading` bullet, `status` status row). No new roles, commands, or env vars.
- Subagent task commits omit the Co-Authored-By trailer. No `--no-verify`.

---

## File Structure

- **Create** `Private/Get-GenAITuiBottomLayout.ps1` — `Get-GenAITuiInputLayout` + `Get-GenAITuiBottomLayout` + `Get-GenAITuiStatusRow` (pure geometry).
- **Create** `Private/Format-GenAIFooter.ps1` — the footer line (pure).
- **Modify** `Private/Get-GenAITuiFrame.ps1` — the bottom section (status/input/footer/popup anchor/reverse-search) + `CursorRow`.
- **Modify** `Private/Invoke-GenAITuiRender.ps1` — cursor row from the frame.
- **Modify** `Private/Update-GenAITuiHeader.ps1` — also populate `$State.FooterData`.
- **Modify** `Private/Convert-GenAITuiEvent.ps1` (mouse `viewBottom`), `Private/Update-GenAITuiState.ps1` (scroll geometry), `Private/Invoke-GenAITuiLoop.ps1` (spinner rows, echo/bullet chrome), `Private/Read-GenAIPrompt.ps1` + the 5 internal spinner callers (spinner rows).
- **Tests** `tests/Private.TuiBottomLayout.Tests.ps1`, `tests/Private.Footer.Tests.ps1` (new) + frame-test extensions/updates.
- **Modify** `README.md`, `CLAUDE.md` (Task 3).

---

## Task 1: Pure geometry + footer formatter

**Files:** Create `Private/Get-GenAITuiBottomLayout.ps1`, `Private/Format-GenAIFooter.ps1`, `tests/Private.TuiBottomLayout.Tests.ps1`, `tests/Private.Footer.Tests.ps1`.

**Interfaces (produced — later tasks consume EXACTLY these):**
- `Get-GenAITuiInputLayout -Prompt <string> -Buffer <string> -Cursor <int> -Width <int>` → `@{ Rows = [string[]] (1..5 shown rows of the char-wrapped prompt+buffer, windowed to keep the cursor row visible, tail-preferred); CursorRow = [int] (0-based within SHOWN rows); CursorCol = [int] (0-based within the row); TotalRows = [int] }`. `innerW = [Math]::Max(1, $Width - 4)`. The composed text is `$Prompt + $Buffer`; the cursor sits at composed index `$Prompt.Length + $Cursor` (may equal the text length — an end-of-text cell, so wrapping uses `TotalRows = [Math]::Max(1, [Math]::Ceiling((len + 1) / innerW))`).
- `Get-GenAITuiBottomLayout -State <hashtable>` → `@{ Boxed = [bool]; InteriorRows = [int]; ViewH = [int]; StatusRowIdx = [int]; BoxTopIdx = [int]; FooterRowIdx = [int] }` (all 1-based screen rows; `BoxTopIdx`/`FooterRowIdx` = 0 when not boxed). Boxed: `InteriorRows` = 1 when `State.ReverseSearch.Active`, else the input layout's shown-row count (1..5); `ViewH = H - headerH - InteriorRows - 4` (status 1 + borders 2 + footer 1); `StatusRowIdx = headerH + ViewH + 1`; `BoxTopIdx = StatusRowIdx + 1`; `FooterRowIdx = H`. Unboxed: `ViewH = H - headerH - 2; StatusRowIdx = H - 1` (exactly today). `headerH = Get-GenAITuiHeaderHeight`.
- `Get-GenAITuiStatusRow -State <hashtable>` → `[int]` — just `(Get-GenAITuiBottomLayout -State $State).StatusRowIdx` (the spinner-row shim).
- `Format-GenAIFooter -Session <string> -Model <string> -Provider <string> -GitSpan <string> -TaskDone <int> -TaskTotal <int> -Width <int>` → one string: ` <session> · <model> · <gitspan> · task <done>/<total>` — each segment included only when non-empty (`Provider` prepends `provider:` to the model segment as `<provider>:<model>` when Provider is non-empty and not `stark`; task segment only when `TaskTotal -gt 0`), joined by ` · ` (`[char]0x00B7`), left-padded one space, ellipsis-truncated to `Width` (`[char]0x2026`).

- [ ] **Step 1: Write the failing tests** — `tests/Private.TuiBottomLayout.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiInputLayout' {
    It 'lays a short input on one row with the cursor after the prompt' {
        InModuleScope PowerGenAI {
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer 'hi' -Cursor 2 -Width 40   # innerW 36
            $l.TotalRows | Should -Be 1
            @($l.Rows).Count | Should -Be 1
            $l.Rows[0] | Should -Be '> hi'
            $l.CursorRow | Should -Be 0
            $l.CursorCol | Should -Be 4
        }
    }
    It 'wraps across rows character-based and places the cursor by div/mod' {
        InModuleScope PowerGenAI {
            # innerW = 10 - prompt '> ' (2) + 18 chars = 20 composed -> 3 rows (20+1 over 10)
            $buf = 'abcdefghijklmnopqr'
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor 18 -Width 14
            $l.TotalRows | Should -Be 3
            $l.Rows[0] | Should -Be '> abcdefgh'
            $l.Rows[1] | Should -Be 'ijklmnopqr'
            $l.CursorRow | Should -Be 2      # composed idx 20 -> row 2
            $l.CursorCol | Should -Be 0
        }
    }
    It 'caps shown rows at five and windows to keep the cursor visible (tail preferred)' {
        InModuleScope PowerGenAI {
            $buf = ('x' * 100)                                # innerW 10 -> 11 total rows
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor 100 -Width 14
            $l.TotalRows | Should -Be 11
            @($l.Rows).Count | Should -Be 5
            $l.CursorRow | Should -Be 4                       # cursor on the last shown row
            $l.Rows[4].Length | Should -BeLessOrEqual 10
            # cursor at the START edits the head: window slides so row 0 is shown
            $l2 = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor 0 -Width 14
            $l2.CursorRow | Should -Be 0
            $l2.Rows[0] | Should -Be '> xxxxxxxx'
        }
    }
}
Describe 'Get-GenAITuiBottomLayout' {
    It 'degrades to the classic layout on small terminals' {
        InModuleScope PowerGenAI {
            $s = @{ Height = 12; Width = 90; Input = @{ Buffer = ''; Cursor = 0; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $false } }
            $b = Get-GenAITuiBottomLayout -State $s
            $b.Boxed | Should -BeFalse
            $b.StatusRowIdx | Should -Be 11                    # H-1, exactly today
            $b.ViewH | Should -Be (12 - (Get-GenAITuiHeaderHeight) - 2)
        }
    }
    It 'computes the boxed geometry and grows with wrapped input' {
        InModuleScope PowerGenAI {
            $hh = Get-GenAITuiHeaderHeight
            $s = @{ Height = 30; Width = 90; Input = @{ Buffer = 'hi'; Cursor = 2; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $false } }
            $b = Get-GenAITuiBottomLayout -State $s
            $b.Boxed | Should -BeTrue
            $b.InteriorRows | Should -Be 1
            $b.ViewH | Should -Be (30 - $hh - 1 - 4)
            $b.StatusRowIdx | Should -Be ($hh + $b.ViewH + 1)
            $b.BoxTopIdx | Should -Be ($b.StatusRowIdx + 1)
            $b.FooterRowIdx | Should -Be 30
            $s.Input.Buffer = ('y' * 200); $s.Input.Cursor = 200   # innerW 86 -> 3 rows
            (Get-GenAITuiBottomLayout -State $s).InteriorRows | Should -Be 3
        }
    }
    It 'forces one interior row during reverse-search' {
        InModuleScope PowerGenAI {
            $s = @{ Height = 30; Width = 90; Input = @{ Buffer = ('y' * 200); Cursor = 200; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $true } }
            (Get-GenAITuiBottomLayout -State $s).InteriorRows | Should -Be 1
        }
    }
    It 'Get-GenAITuiStatusRow returns the layout status row' {
        InModuleScope PowerGenAI {
            $s = @{ Height = 12; Width = 90; Input = @{ Buffer = ''; Cursor = 0; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $false } }
            Get-GenAITuiStatusRow -State $s | Should -Be 11
        }
    }
}
```

And `tests/Private.Footer.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAIFooter' {
    It 'joins present segments with middle dots' {
        InModuleScope PowerGenAI {
            $f = Format-GenAIFooter -Session 'default' -Model 'opus' -Provider 'claude' -GitSpan 'main*' -TaskDone 2 -TaskTotal 4 -Width 80
            $mid = [char]0x00B7
            $f | Should -Be (' default ' + $mid + ' claude:opus ' + $mid + ' main* ' + $mid + ' task 2/4')
        }
    }
    It 'omits empty segments, the stark provider prefix, and the task segment when no task' {
        InModuleScope PowerGenAI {
            $f = Format-GenAIFooter -Session 'default' -Model 'gemini-3.1-pro-preview' -Provider 'stark' -GitSpan '' -TaskDone 0 -TaskTotal 0 -Width 80
            $mid = [char]0x00B7
            $f | Should -Be (' default ' + $mid + ' gemini-3.1-pro-preview')
        }
    }
    It 'ellipsis-truncates to the width' {
        InModuleScope PowerGenAI {
            $f = Format-GenAIFooter -Session ('s' * 60) -Model 'opus' -Provider '' -GitSpan '' -TaskDone 0 -TaskTotal 0 -Width 20
            $f.Length | Should -BeLessOrEqual 20
            $f[-1] | Should -Be ([char]0x2026)
        }
    }
}
```

- [ ] **Step 2: Run them, verify they fail** (functions not recognized).

- [ ] **Step 3: Implement** — `Private/Get-GenAITuiBottomLayout.ps1`:

```powershell
function Get-GenAITuiInputLayout {
    <# .SYNOPSIS Character-wrap the input (prompt + buffer) into 1..5 shown rows with cursor mapping.
       .DESCRIPTION Pure. innerW = Width - 4 (the box interior). The cursor may sit one past the end
       (an end-of-text cell), so TotalRows counts len+1 cells. When TotalRows > 5, a 5-row window is
       shown keeping the cursor row visible (tail-preferred). Rows/CursorRow/CursorCol describe the
       SHOWN window. .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([string]$Prompt = '', [string]$Buffer = '', [int]$Cursor = 0, [Parameter(Mandatory = $true)][int]$Width)
    $innerW = [Math]::Max(1, $Width - 4)
    $text = $Prompt + $Buffer
    $curIdx = $Prompt.Length + [Math]::Max(0, [Math]::Min($Cursor, $Buffer.Length))
    $total = [Math]::Max(1, [int][Math]::Ceiling(($text.Length + 1) / [double]$innerW))
    $curRowAbs = [int][Math]::Floor($curIdx / $innerW)
    $curCol = $curIdx % $innerW
    $shownCount = [Math]::Min(5, $total)
    $winStart = 0
    if ($total -gt 5) {
        $winStart = [Math]::Max(0, [Math]::Min($curRowAbs - 4, $total - 5))
        if ($curRowAbs -ge ($winStart + 5)) { $winStart = $curRowAbs - 4 }
        if ($curRowAbs -lt $winStart) { $winStart = $curRowAbs }
    }
    $rows = [System.Collections.Generic.List[string]]::new()
    for ($r = $winStart; $r -lt ($winStart + $shownCount); $r++) {
        $start = $r * $innerW
        $len = [Math]::Max(0, [Math]::Min($innerW, $text.Length - $start))
        $rows.Add($(if ($len -gt 0) { $text.Substring($start, $len) } else { '' }))
    }
    return @{ Rows = $rows.ToArray(); CursorRow = ($curRowAbs - $winStart); CursorCol = $curCol; TotalRows = $total }
}

function Get-GenAITuiBottomLayout {
    <# .SYNOPSIS The single geometry source for the TUI's bottom region (status/input/footer).
       .DESCRIPTION Pure. Boxed (Height>=15 and Width>=40): status row, a rounded input box growing
       1..5 interior rows with the wrapped input (1 during reverse-search), and a footer on the last
       row; ViewH shrinks to fit. Unboxed: EXACTLY the classic layout (status H-1, input H). Used by
       the frame, the mouse mapping, the scroll geometry, and every spinner row - so the bottom
       region can never disagree with itself. .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)
    $H = [int]$State.Height
    $W = [int]$State.Width
    $hh = Get-GenAITuiHeaderHeight
    $boxed = ($H -ge 15 -and $W -ge 40)
    if (-not $boxed) {
        return @{ Boxed = $false; InteriorRows = 1; ViewH = [Math]::Max(1, $H - $hh - 2); StatusRowIdx = $H - 1; BoxTopIdx = 0; FooterRowIdx = 0 }
    }
    $interior = 1
    if (-not ($State.ReverseSearch -and $State.ReverseSearch.Active)) {
        $promptLabel = [string]$State.InputPrompt
        if ([string]::IsNullOrEmpty($promptLabel)) { $promptLabel = '> ' }
        $vimMode = [string]$State.Input.VimMode
        if ($vimMode -eq 'Normal') { $promptLabel = '[N] ' + $promptLabel }
        elseif ($vimMode -eq 'Visual') { $promptLabel = '[V] ' + $promptLabel }
        $il = Get-GenAITuiInputLayout -Prompt $promptLabel -Buffer ([string]$State.Input.Buffer) -Cursor ([int]$State.Input.Cursor) -Width $W
        $interior = @($il.Rows).Count
    }
    $viewH = [Math]::Max(1, $H - $hh - $interior - 4)
    $statusRow = $hh + $viewH + 1
    return @{ Boxed = $true; InteriorRows = $interior; ViewH = $viewH; StatusRowIdx = $statusRow; BoxTopIdx = $statusRow + 1; FooterRowIdx = $H }
}

function Get-GenAITuiStatusRow {
    <# .SYNOPSIS The 1-based screen row of the status line (where the thinking spinner writes). #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)
    return [int](Get-GenAITuiBottomLayout -State $State).StatusRowIdx
}
```

And `Private/Format-GenAIFooter.ps1`:

```powershell
function Format-GenAIFooter {
    <# .SYNOPSIS The footer strip under the input box: ' session · provider:model · git · task d/t'.
       .DESCRIPTION Pure. Segments included only when present: session; model (prefixed
       '<provider>:' when Provider is non-empty and not 'stark'); the git span; 'task d/t' when
       TaskTotal > 0. Joined with middle dots, one-space left pad, ellipsis-fit to Width.
       .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([string]$Session = '', [string]$Model = '', [string]$Provider = '', [string]$GitSpan = '',
          [int]$TaskDone = 0, [int]$TaskTotal = 0, [Parameter(Mandatory = $true)][int]$Width)
    $mid = [char]0x00B7
    $segs = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($Session)) { $segs.Add($Session) }
    $modelSeg = $Model
    if (-not [string]::IsNullOrWhiteSpace($Provider) -and $Provider -ne 'stark' -and -not [string]::IsNullOrWhiteSpace($Model)) { $modelSeg = $Provider + ':' + $Model }
    if (-not [string]::IsNullOrWhiteSpace($modelSeg)) { $segs.Add($modelSeg) }
    if (-not [string]::IsNullOrWhiteSpace($GitSpan)) { $segs.Add($GitSpan) }
    if ($TaskTotal -gt 0) { $segs.Add('task ' + $TaskDone + '/' + $TaskTotal) }
    $line = ' ' + ($segs -join (' ' + $mid + ' '))
    if ($line.Length -gt $Width) { $line = $line.Substring(0, [Math]::Max(0, $Width - 1)) + [char]0x2026 }
    return $line
}
```

- [ ] **Step 4: Run them, verify they pass; confirm 0 non-ASCII bytes in both new files.** If the window math disagrees with a test, fix the CODE to the test's expectation (the tests are the contract).

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiBottomLayout.ps1 Private/Format-GenAIFooter.ps1 tests/Private.TuiBottomLayout.Tests.ps1 tests/Private.Footer.Tests.ps1
git commit -m "feat(tui): pure bottom-region geometry (input wrap layout) + footer formatter"
```

---

## Task 2: Frame bottom section + renderer cursor

**Files:** Modify `Private/Get-GenAITuiFrame.ps1` (the section from `# --- Status row (H-1) ---` through the final `return`), `Private/Invoke-GenAITuiRender.ps1` (the cursor line), `Private/Update-GenAITuiHeader.ps1` (FooterData). Tests: extend/update frame tests.

**Interfaces:**
- Consumes: Task 1's three helpers + `Format-GenAIFooter`; `$State.FooterData` = `@{ Session; Model; Provider; GitSpan; TaskDone; TaskTotal }` (may be absent → footer renders from empty strings).
- Produces: the frame returns `@{ Rows; CursorCol; CursorRow }`; `$viewH` throughout the frame comes from the layout (replacing `$viewH = $H - (Get-GenAITuiHeaderHeight) - 2` at the top of the function).

- [ ] **Step 1: Rework the frame.** At the top, replace `$viewH = $H - (Get-GenAITuiHeaderHeight) - 2` with:

```powershell
    $bottom = Get-GenAITuiBottomLayout -State $State
    $viewH = [int]$bottom.ViewH
```

Then replace everything from `# --- Status row (H-1) ---` to the end of the function (the current status row build, reverse-search early return, input row build, autocomplete overlay, and final return — currently lines ~129-203) with the layout-driven build. UNBOXED must reproduce today's rows byte-for-byte; BOXED adds the box + footer. The complete replacement:

```powershell
    # --- Status row (position from the bottom layout) ---
    $scrollTxt = 'LIVE'
    if ($offset -gt 0) {
        $scrollTxt = if ($startIdx -eq 0) { 'TOP' } else { [string][int](100 * $startIdx / [Math]::Max(1, $vis.Count - $viewH)) + '%' }
    }
    $newTxt = ''; if ([int]$State.NewWhileScrolled -gt 0) { $newTxt = '  [' + $State.NewWhileScrolled + ' new]' }
    $extra = ''; if (-not [string]::IsNullOrWhiteSpace([string]$State.Status)) { $extra = '  ' + $State.Status }
    $rows.Add((& $colorRow (& $padRow ('  ' + $scrollTxt + $newTxt + $extra)) 'status'))

    # --- Input area ---
    $promptLabel = [string]$State.InputPrompt
    if ([string]::IsNullOrEmpty($promptLabel)) { $promptLabel = '> ' }
    $maxLabel = $W - 10
    if ($promptLabel.Length -gt $maxLabel) { $promptLabel = $promptLabel.Substring(0, $maxLabel - 3) + '...' }
    $vimMode = [string]$State.Input.VimMode
    if ($vimMode -eq 'Normal') { $promptLabel = '[N] ' + $promptLabel }
    elseif ($vimMode -eq 'Visual') { $promptLabel = '[V] ' + $promptLabel }

    $cursorRow = $H          # default: classic input row at the bottom
    $cursorCol = 1

    if (-not $bottom.Boxed) {
        # Classic single-row input (byte-for-byte today's behavior).
        if ($State.ReverseSearch -and $State.ReverseSearch.Active) {
            $q = [string]$State.ReverseSearch.Query
            $match = [string]$State.ReverseSearch.Match
            $rsLabel = "(reverse-i-search)``" + $q + "``: "
            $rsText = $rsLabel + $match
            $rows.Add((& $colorRow (& $padRow $rsText) 'Yellow'))
            return @{ Rows = $rows.ToArray(); CursorCol = [Math]::Min($W, $rsLabel.Length + 1); CursorRow = $H }
        }
        $buf = [string]$State.Input.Buffer
        $cur = [int]$State.Input.Cursor
        $avail = $W - $promptLabel.Length
        $viewStart = [Math]::Max(0, $cur - $avail + 1)
        $viewLen = [Math]::Min($buf.Length - $viewStart, $avail)
        $view = if ($viewLen -gt 0) { $buf.Substring($viewStart, $viewLen) } else { '' }
        $rows.Add((& $colorRow (& $padRow ($promptLabel + $view)) 'input'))
        $cursorCol = $promptLabel.Length + ($cur - $viewStart) + 1
        $cursorRow = $H
    } else {
        # Rounded input box (grows with wrapped input) + footer.
        $innerW = [Math]::Max(1, $W - 4)
        $bh = [char]0x2500
        $topLine = [string][char]0x256D + ([string]$bh * ($W - 2)) + [string][char]0x256E
        $botLine = [string][char]0x2570 + ([string]$bh * ($W - 2)) + [string][char]0x256F
        $rows.Add((& $colorRow $topLine 'separator'))
        if ($State.ReverseSearch -and $State.ReverseSearch.Active) {
            $q = [string]$State.ReverseSearch.Query
            $match = [string]$State.ReverseSearch.Match
            $rsLabel = "(reverse-i-search)``" + $q + "``: "
            $inner = $rsLabel + $match
            if ($inner.Length -gt $innerW) { $inner = $inner.Substring(0, $innerW) }
            $rows.Add((& $colorRow ([string][char]0x2502 + ' ' + $inner.PadRight($innerW) + ' ' + [string][char]0x2502) 'input'))
            $cursorRow = [int]$bottom.BoxTopIdx + 1
            $cursorCol = [Math]::Min($W - 2, $rsLabel.Length + 3)
        } else {
            $il = Get-GenAITuiInputLayout -Prompt $promptLabel -Buffer ([string]$State.Input.Buffer) -Cursor ([int]$State.Input.Cursor) -Width $W
            foreach ($ir in @($il.Rows)) {
                $rows.Add((& $colorRow ([string][char]0x2502 + ' ' + ([string]$ir).PadRight($innerW) + ' ' + [string][char]0x2502) 'input'))
            }
            $cursorRow = [int]$bottom.BoxTopIdx + 1 + [int]$il.CursorRow
            $cursorCol = 3 + [int]$il.CursorCol
        }
        $rows.Add((& $colorRow $botLine 'separator'))
        $fd = $State.FooterData
        $footer = Format-GenAIFooter -Session ([string]$fd.Session) -Model ([string]$fd.Model) -Provider ([string]$fd.Provider) -GitSpan ([string]$fd.GitSpan) -TaskDone ([int]$fd.TaskDone) -TaskTotal ([int]$fd.TaskTotal) -Width $W
        $rows.Add((& $colorRow (& $padRow $footer) 'notice-dim'))
    }

    # --- Autocomplete dropdown (overlaid directly above the input area) ---
    if ($State.Autocomplete -and $State.Autocomplete.Visible -and @($State.Autocomplete.Candidates).Count -gt 0) {
        $cands = @($State.Autocomplete.Candidates)
        $sel = [int]$State.Autocomplete.Selected
        if ($sel -lt 0) { $sel = 0 }
        if ($sel -ge $cands.Count) { $sel = $cands.Count - 1 }

        $maxPopup = [Math]::Min(8, [Math]::Max(1, $viewH))
        $k = [Math]::Min($cands.Count, $maxPopup)
        $winStart = 0
        if ($sel -ge $k) { $winStart = $sel - $k + 1 }
        $shown = @($cands[$winStart..($winStart + $k - 1)])

        $nameW = 0
        foreach ($c in $shown) { $nameW = [Math]::Max($nameW, ('/' + [string]$c.Name).Length) }
        $nameW = [Math]::Min($nameW, [Math]::Max(4, $W - 12))

        # 0-based index of the row just above the input area: classic = H-2 (above the input row);
        # boxed = BoxTopIdx-2 (above the box top).
        $anchorEnd = if ($bottom.Boxed) { [int]$bottom.BoxTopIdx - 2 } else { $H - 2 }
        for ($j = 0; $j -lt $k; $j++) {
            $c = $shown[$j]
            $absIdx = $winStart + $j
            $label = '/' + [string]$c.Name
            if ($label.Length -gt $nameW) { $label = $label.Substring(0, $nameW) }
            $more = ''
            if ($j -eq ($k - 1) -and $cands.Count -gt $k) { $more = '  (+' + ($cands.Count - $k) + ' more)' }
            $text = '  ' + $label.PadRight($nameW) + '  ' + [string]$c.Description + $more
            $plain = & $padRow $text
            $rowIdx = ($anchorEnd - $k) + $j + 1
            if ($rowIdx -ge 0 -and $rowIdx -lt $rows.Count) {
                if ($absIdx -eq $sel) {
                    $rows[$rowIdx] = "$e[7m" + $plain + "$e[0m"
                } else {
                    $rows[$rowIdx] = & $colorRow $plain 'Cyan'
                }
            }
        }
    }

    return @{ Rows = $rows.ToArray(); CursorCol = $cursorCol; CursorRow = $cursorRow }
}
```

VERIFY against the current file before replacing: the excerpt above mirrors today's code for the unboxed path and the popup windowing — if the current file differs (drift), preserve the current behavior for the unboxed path and adapt. Note the popup's classic row math `($anchorEnd - $k) + $j + 1` with `anchorEnd = H-2` equals today's `($H - 1 - $k) + $j` — confirm the equality holds before committing.

- [ ] **Step 2: Renderer cursor** — in `Private/Invoke-GenAITuiRender.ps1`, the final cursor line currently reads:

```powershell
    [void]$sb.Append("$e[" + $Frame.Rows.Count + ";" + [int]$Frame.CursorCol + "H$e[?25h$e[?2026l")
```

Replace with:

```powershell
    $curRow = if ($Frame.ContainsKey('CursorRow') -and [int]$Frame.CursorRow -ge 1) { [int]$Frame.CursorRow } else { $Frame.Rows.Count }
    [void]$sb.Append("$e[" + $curRow + ";" + [int]$Frame.CursorCol + "H$e[?25h$e[?2026l")
```

(If `$Frame` is a hashtable without ContainsKey on that shape, use `$null -ne $Frame.CursorRow` — match the file's style.)

- [ ] **Step 3: FooterData** — in `Private/Update-GenAITuiHeader.ps1`, after the existing `$State.Header.GitText = ...` / `GitRole = ...` lines, add:

```powershell
    $task = Get-GenAITuiTaskSnapshot
    $State.FooterData = @{
        Session  = $(if ($script:genAIActiveSession) { [string]$script:genAIActiveSession.Name } else { '' })
        Model    = $(if ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { [string](Get-GenAIDefaultModel) })
        Provider = $(if ($script:genAIProvider) { [string]$script:genAIProvider.Name } else { '' })
        GitSpan  = [string]$script:genAIGitProbe.Span.Text
        TaskDone = $(if ($task) { [int]$task.Done } else { 0 })
        TaskTotal = $(if ($task) { [int]$task.Total } else { 0 })
    }
```

- [ ] **Step 4: Frame tests.** Extend the frame test file (or `tests/Private.TuiTaskPanel.Tests.ps1`-style state builders) with: (a) a BOXED state (Width 90, Height 30, `FooterData` set) → joined rows contain the box corners (`[char]0x256D`/`[char]0x2570`), the footer text (e.g. session name), row count exactly 30, `CursorRow = BoxTopIdx + 1` for an empty buffer; (b) an UNBOXED state (Height 12) → NO box corner chars, status at H-1 content, CursorRow = H — i.e., today's shape. Then run the whole existing frame/TUI test set (`Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1,./tests/Private.TuiTaskPanel.Tests.ps1,./tests/Private.TuiVisCache.Tests.ps1,./tests/Private.TuiSelection.Tests.ps1 -Output Detailed` plus any other frame-consuming file from `grep -l "Get-GenAITuiFrame" tests/*.ps1`). Any failure that encodes the OLD bottom layout on a BOXED-sized fixture is expected — update the expectation (document every one); unboxed fixtures must pass unchanged. If a fixture lacks `Input`/`InputPrompt`/`ReverseSearch` fields the layout needs, add those fields to the FIXTURE (the loop state always has them).

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiFrame.ps1 Private/Invoke-GenAITuiRender.ps1 Private/Update-GenAITuiHeader.ps1 tests/<touched test files>
git commit -m "feat(tui): rounded input box + footer strip in the frame (layout-driven, classic degrade)"
```

---

## Task 3: Geometry wiring + reply chrome + docs

**Files:** Modify `Private/Convert-GenAITuiEvent.ps1`, `Private/Update-GenAITuiState.ps1`, `Private/Invoke-GenAITuiLoop.ps1`, `Private/Read-GenAIPrompt.ps1`, `Public/New-GenAIFeature.ps1`, `Public/Set-GenAITask.ps1`, `Public/Set-GenAICompaction.ps1`, `Private/Invoke-GenAIApplyFromInstruction.ps1`, `README.md`, `CLAUDE.md`.

- [ ] **Step 1: Mouse mapping** — in `Private/Convert-GenAITuiEvent.ps1`, the line `$viewTop = (Get-GenAITuiHeaderHeight) + 1; $viewBottom = $H - 2` becomes:

```powershell
            $viewTop = (Get-GenAITuiHeaderHeight) + 1; $viewBottom = $viewTop + [int](Get-GenAITuiBottomLayout -State $State).ViewH - 1
```

Also update the CBH's stale "Screen rows: ... 4..H-2 viewport, H-1 status, H input" sentence to describe the layout-driven geometry.

- [ ] **Step 2: Reducer scroll geometry** — `grep -n "Height - \|HeaderHeight" Private/Update-GenAITuiState.ps1` and, for every hit that computes the VIEWPORT height or clamps `ScrollOffset` against it (e.g. the Resize reclamp, Page amounts), replace the inline `... - 2` math with `(Get-GenAITuiBottomLayout -State $State).ViewH` (or `$viewTop + ViewH - 1` bounds). Do NOT touch hits that are about other rows (e.g. spinner positioning is not in this file). List every changed line in your report. If a hit is ambiguous, leave it and flag it in the report instead of guessing.

- [ ] **Step 3: Spinner rows** — every spinner call currently passes `-Row ([int]$state.Height - 1)` or `-Row ([int]$script:genAITuiState.Height - 1)` (13 sites across `Invoke-GenAITuiLoop.ps1` ×7, `Read-GenAIPrompt.ps1` ×1, `New-GenAIFeature.ps1`, `Set-GenAITask.ps1` ×2 regions, `Set-GenAICompaction.ps1`, `Invoke-GenAIApplyFromInstruction.ps1` — find them ALL: `grep -rn "GenAISpinner" Public/ Private/ --include="*.ps1" | grep -v "function "`). Replace each `-Row (...Height - 1)` argument with `-Row (Get-GenAITuiStatusRow -State $state)` / `-Row (Get-GenAITuiStatusRow -State $script:genAITuiState)` (match each site's existing state variable; `Read-GenAIPrompt` uses its local alias). The `-Col 3 -MaxLen/-Len` args stay.

- [ ] **Step 4: Reply/echo chrome** — in `Private/Invoke-GenAITuiLoop.ps1`:

(a) The user echo (currently `Add-GenAITuiLine -State $state -Text ('> ' + $userInput) -Color 'user-echo'`) becomes:

```powershell
                        if ($state.Lines.Count -gt 0 -and -not [string]::IsNullOrEmpty([string]$state.Lines[$state.Lines.Count - 1].Text)) {
                            Add-GenAITuiLine -State $state -Text '' -Color 'text'
                        }
                        Add-GenAITuiLine -State $state -Text ([string][char]0x276F + ' ' + $userInput) -Color 'user-echo'
```

(b) First-reply-line bullet: in the `$appendLine` closure, after the spinner-stop block and BEFORE `Add-GenAITuiLine`, insert:

```powershell
        if ($script:genAITuiReplyBullet) {
            $script:genAITuiReplyBullet = $false
            $bullet = [string][char]0x25CF + ' '
            if ($Segments) { $Segments = @(@{ Text = $bullet; Color = 'heading' }) + @($Segments) }
            $Text = $bullet + $Text
        }
```

(c) Set the flag before EACH of the two `Invoke-GenAIChatTurn ... -OnLine $appendLine` calls (the plain-chat branch and the Prompt-command branch): `$script:genAITuiReplyBullet = $true`. After each turn completes (the line after the `finally` block that stops the spinner, where the header timing is updated), add a closing blank line + flag reset:

```powershell
                                        $script:genAITuiReplyBullet = $false
                                        Add-GenAITuiLine -State $state -Text '' -Color 'text'
```

Also initialize `$script:genAITuiReplyBullet = $false` next to the other `$script:genAITui*` initializations near the top of the loop function.

- [ ] **Step 5: Sweep + full suite + lint.** Run the TUI test files (`grep -l "Invoke-GenAITuiLoop\|Convert-GenAITuiEvent\|Update-GenAITuiState" tests/*.ps1` + the frame files from Task 2), then `./build.ps1 -Task Test` → 0 failed, `./build.ps1 -Task Lint` → 0 errors. Update only OLD-layout-encoding expectations (document each).

- [ ] **Step 6: Docs.** README "Using it"/TUI description: one short paragraph — input is a rounded box that wraps across up to 5 rows; a footer strip shows session · model · git · task at a glance; replies open with a `●` bullet and the thinking status shows live verbs + elapsed seconds. CLAUDE.md TUI bullet: a concise sentence naming `Get-GenAITuiBottomLayout` (single geometry source: frame + mouse + scroll + spinner rows), the input box + footer, and the `Height<15`/`Width<40` classic degrade. No new commands/env vars (README coverage guards unaffected).

- [ ] **Step 7: Commit**

```bash
git add Private/Convert-GenAITuiEvent.ps1 Private/Update-GenAITuiState.ps1 Private/Invoke-GenAITuiLoop.ps1 Private/Read-GenAIPrompt.ps1 Public/New-GenAIFeature.ps1 Public/Set-GenAITask.ps1 Public/Set-GenAICompaction.ps1 Private/Invoke-GenAIApplyFromInstruction.ps1 README.md CLAUDE.md tests/<touched test files>
git commit -m "feat(tui): layout-driven geometry wiring + CC-style reply chrome (echo, bullet, spacing)"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** input box (borders/growth/degrade/cursor math, Task 1+2) → spec SP3 ¶1; footer (Task 1 formatter + Task 2 FooterData + frame row) → spec SP3 ¶2; reply/echo chrome (Task 3 Step 4) → spec SP3 ¶3; one-geometry-source (layout helpers consumed by frame/mouse/reducer/spinner rows, Tasks 1-3) → spec SP3 ¶1 "derive from ONE computed input-area height"; docs (Task 3 Step 6) → spec Testing. Reverse-search inside the box (1 interior row) and the popup anchor generalization are specified concretely.

**Placeholder scan:** none — full code for every step; the grep-driven steps (reducer geometry, spinner sites) name the exact search, the exact replacement, and require per-line reporting; Task 2 Step 1 carries the full replacement with an explicit drift-verify instruction.

**Type consistency:** the layout shapes (`Rows/CursorRow/CursorCol/TotalRows`; `Boxed/InteriorRows/ViewH/StatusRowIdx/BoxTopIdx/FooterRowIdx`) are produced in Task 1, tested there, and consumed with the same names in Task 2's frame code and Task 3's wiring; `FooterData` keys (Session/Model/Provider/GitSpan/TaskDone/TaskTotal) match `Format-GenAIFooter`'s parameters; `CursorRow` flows frame→renderer with a fallback; the vim-prefix prompt composition in `Get-GenAITuiBottomLayout` matches the frame's (same `[N] `/`[V] ` prefixes) so the interior-row count and the frame's rendered rows can never diverge.

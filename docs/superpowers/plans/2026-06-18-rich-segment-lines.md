# Rich Segment-Lines (Bordered Tables + Inline-Span Color) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Render markdown pipe-tables as bordered, width-fit tables with colored cells, and color inline spans (code/bold/status glyphs) within a line, via an additive segment-based line model.

**Architecture:** A scrollback line gains an optional `Segments = @( @{ Text; Color }, … )` field whose texts concatenate to the existing plain `Text`. New pure helpers parse inline spans and format table blocks into segment-lines; the stream reducer emits segments (buffering table blocks); the TUI wrap map and frame render segments; selection/copy stay in plain-text space. Lines without `Segments` render exactly as today (backward-compatible).

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Spec: `docs/superpowers/specs/2026-06-18-rich-segment-lines-design.md`.

## Global Constraints

- **PowerShell 7.6+ only.** Modern syntax (`??`, `?.`, ternary) allowed.
- **Each helper is `Private/` and pure** unless noted; no network, no host I/O in pure helpers.
- **Color names** must be keys of the frame `$colorMap`: `Black DarkBlue DarkGreen DarkCyan DarkRed DarkMagenta DarkYellow Gray DarkGray Blue Green Cyan Red Magenta Yellow White`.
- **Backward compatibility is a hard requirement:** any line/row without a `Segments` field must render byte-identically to today. Every renderer change branches on `Segments` presence.
- **Plain-text invariant:** for any segment list, `(segs | %{ $_.Text }) -join ''` equals the line's plain display text used for width/selection/copy.
- **Tests:** Pester 5, `InModuleScope PowerGenAI`, no network/host. Run a single file with:
  `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`
- **Lint:** `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/<file> -Settings ./PSScriptAnalyzerSettings.psd1"` — 0 Errors (Warnings on unused params/ShouldProcess acceptable).
- **Commit cadence:** one commit per task. End commit messages with the project's Co-Authored-By trailer.

---

### Task 1: `Get-GenAIInlineSegment` — line → colored segments

**Files:**
- Create: `Private/Get-GenAIInlineSegment.ps1`
- Test: `tests/Private.InlineSegment.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Get-GenAIInlineSegment -Line <string> -BaseColor <string> [-InCodeBlock] -> @( @{ Text=<string>; Color=<string> }, … )`. Segment texts concatenate to the marker-stripped display text. Inside a code block returns one segment `@{ Text=$Line; Color=$BaseColor }`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.InlineSegment.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIInlineSegment' {
    It 'returns one base-color segment for plain text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'hello world' -BaseColor 'Gray')
            $s.Count | Should -Be 1
            $s[0].Text | Should -Be 'hello world'
            $s[0].Color | Should -Be 'Gray'
        }
    }
    It 'colors inline code cyan and strips backticks' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'run `Get-Date` now' -BaseColor 'Gray')
            ($s | ForEach-Object Text) -join '' | Should -Be 'run Get-Date now'
            ($s | Where-Object Color -eq 'Cyan').Text | Should -Be 'Get-Date'
        }
    }
    It 'colors bold white and strips asterisks' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a **bold** b' -BaseColor 'Gray')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a bold b'
            ($s | Where-Object Color -eq 'White').Text | Should -Be 'bold'
        }
    }
    It 'colors status glyphs (green/yellow/red)' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line ([char]0x2705 + ' ok ' + [char]0x26A0 + ' warn ' + [char]0x274C) -BaseColor 'Gray')
            ($s | Where-Object Color -eq 'Green').Count  | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'Yellow').Count | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'Red').Count    | Should -BeGreaterThan 0
        }
    }
    It 'does no inline parsing inside a code block' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'x = `y` + **z**' -BaseColor 'Cyan' -InCodeBlock)
            $s.Count | Should -Be 1
            $s[0].Text | Should -Be 'x = `y` + **z**'
            $s[0].Color | Should -Be 'Cyan'
        }
    }
    It 'treats an unmatched backtick as literal base text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a ` b' -BaseColor 'Gray')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a ` b'
            ($s | Where-Object Color -eq 'Cyan').Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.InlineSegment.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAIInlineSegment` not recognized.

- [ ] **Step 3: Write minimal implementation**

```powershell
# Private/Get-GenAIInlineSegment.ps1
function Get-GenAIInlineSegment {
    <#
    .SYNOPSIS
        Parses one line into colored display segments (inline code, bold, status glyphs).
    .DESCRIPTION
        Pure. Returns an ordered array of @{ Text; Color } whose texts concatenate to the
        marker-stripped display text. Inline code (`...`) -> Cyan, bold (**...**) -> White, and the
        status glyphs check/cross/warn -> Green/Red/Yellow; markers are stripped. Text outside any
        span uses BaseColor. Inside a fenced code block (-InCodeBlock) the whole line is one segment
        in BaseColor (no parsing). Unmatched markers are literal base text.
    .PARAMETER Line
        The line to parse.
    .PARAMETER BaseColor
        Color for non-span text.
    .PARAMETER InCodeBlock
        When set, returns the line unparsed as a single BaseColor segment.
    .EXAMPLE
        Get-GenAIInlineSegment -Line 'run `x` now' -BaseColor 'Gray'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Line = '', [string]$BaseColor = 'Gray', [switch]$InCodeBlock)

    if ($InCodeBlock) { return @(@{ Text = [string]$Line; Color = $BaseColor }) }

    $pattern = '(`[^`]+`)|(\*\*[^*]+\*\*)|([✅✔✖❌⚠]️?)'
    $segments = [System.Collections.Generic.List[hashtable]]::new()
    $pos = 0
    foreach ($m in [regex]::Matches($Line, $pattern)) {
        if ($m.Index -gt $pos) { $segments.Add(@{ Text = $Line.Substring($pos, $m.Index - $pos); Color = $BaseColor }) }
        if ($m.Groups[1].Success) {
            $segments.Add(@{ Text = $m.Value.Substring(1, $m.Value.Length - 2); Color = 'Cyan' })
        } elseif ($m.Groups[2].Success) {
            $segments.Add(@{ Text = $m.Value.Substring(2, $m.Value.Length - 4); Color = 'White' })
        } else {
            $cp = [int][char]$m.Value[0]
            $color = if ($cp -eq 0x26A0) { 'Yellow' } elseif ($cp -eq 0x274C -or $cp -eq 0x2716) { 'Red' } else { 'Green' }
            $segments.Add(@{ Text = $m.Value; Color = $color })
        }
        $pos = $m.Index + $m.Length
    }
    if ($pos -lt $Line.Length) { $segments.Add(@{ Text = $Line.Substring($pos); Color = $BaseColor }) }
    if ($segments.Count -eq 0) { $segments.Add(@{ Text = [string]$Line; Color = $BaseColor }) }
    return $segments.ToArray()
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run the file from Step 2. Expected: PASS (all 6). Then lint the new file (0 Errors).

- [ ] **Step 5: Commit**

```
git add Private/Get-GenAIInlineSegment.ps1 tests/Private.InlineSegment.Tests.ps1
git commit -m "feat: Get-GenAIInlineSegment - inline-span coloring (code/bold/glyphs)"
```

---

### Task 2: `Test-GenAITableRow` — classify a line for the table state machine

**Files:**
- Create: `Private/Test-GenAITableRow.ps1`
- Test: `tests/Private.TableRow.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Test-GenAITableRow -Line <string> -> 'Pipe' | 'Delimiter' | 'None'`. A table block starts where a `Pipe` row is immediately followed by a `Delimiter` row.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.TableRow.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Test-GenAITableRow' {
    It 'recognizes a pipe row' {
        InModuleScope PowerGenAI { Test-GenAITableRow -Line '| a | b |' | Should -Be 'Pipe' }
    }
    It 'recognizes a delimiter row (with and without colons)' {
        InModuleScope PowerGenAI {
            Test-GenAITableRow -Line '| --- | --- |' | Should -Be 'Delimiter'
            Test-GenAITableRow -Line '|:--|--:|'      | Should -Be 'Delimiter'
        }
    }
    It 'returns None for ordinary text and blank lines' {
        InModuleScope PowerGenAI {
            Test-GenAITableRow -Line 'just a sentence' | Should -Be 'None'
            Test-GenAITableRow -Line ''                | Should -Be 'None'
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TableRow.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not found.

- [ ] **Step 3: Write minimal implementation**

```powershell
# Private/Test-GenAITableRow.ps1
function Test-GenAITableRow {
    <#
    .SYNOPSIS
        Classifies a line for the markdown-table state machine: Pipe, Delimiter, or None.
    .DESCRIPTION
        Pure. A Delimiter row is the markdown header rule (cells of dashes with optional colons,
        e.g. |---|:--:|). A Pipe row is any other line containing a '|'. Everything else is None.
        A table block begins where a Pipe row is immediately followed by a Delimiter row.
    .PARAMETER Line
        The line to classify.
    .EXAMPLE
        Test-GenAITableRow -Line '| a | b |'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Line = '')
    $t = ([string]$Line).Trim()
    if ($t -eq '') { return 'None' }
    if ($t -match '^\|?\s*:?-{1,}:?\s*(\|\s*:?-{1,}:?\s*)*\|?$') { return 'Delimiter' }
    if ($t.Contains('|')) { return 'Pipe' }
    return 'None'
}
```

- [ ] **Step 4: Run tests to verify they pass** — run the file from Step 2 (PASS), then lint (0 Errors).

- [ ] **Step 5: Commit**

```
git add Private/Test-GenAITableRow.ps1 tests/Private.TableRow.Tests.ps1
git commit -m "feat: Test-GenAITableRow - classify pipe/delimiter rows"
```

---

### Task 3: `Format-GenAITable` — table block → bordered segment-lines

**Files:**
- Create: `Private/Format-GenAITable.ps1`
- Test: `tests/Private.FormatTable.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIInlineSegment` (Task 1), `Test-GenAITableRow` (Task 2).
- Produces: `Format-GenAITable -Rows <string[]> -Width <int> [-Ascii] [-Mono] -> @( @{ Text=<plain>; Color='DarkGray'; Segments=@(…) }, … )` — one entry per output line (top border, header, separator, body rows…, bottom border). `Text` is the plain concatenation of `Segments`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.FormatTable.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAITable' {
    BeforeAll {
        $script:rows = @('| Check | Status |', '| --- | --- |', '| Key | ok |', '| TLS | weak |')
    }
    It 'emits top/header/separator/body/bottom lines' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            $out.Count | Should -Be 6   # top, header, sep, 2 body, bottom
            $out[0].Text | Should -Match '^┌'   # top-left corner
            $out[-1].Text | Should -Match '┘$'  # bottom-right corner
        }
    }
    It 'every output line has the same visible width' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            $w = $out[0].Text.Length
            foreach ($l in $out) { $l.Text.Length | Should -Be $w }
        }
    }
    It 'segments concatenate to the plain Text (invariant)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            foreach ($l in @(Format-GenAITable -Rows $R -Width 60)) {
                (($l.Segments | ForEach-Object Text) -join '') | Should -Be $l.Text
            }
        }
    }
    It 'preserves header cell text and body content' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            ($out | ForEach-Object Text) -join "`n" | Should -Match 'Check'
            ($out | ForEach-Object Text) -join "`n" | Should -Match 'weak'
        }
    }
    It 'truncates wide cells with an ellipsis to fit width' {
        InModuleScope PowerGenAI {
            $rows = @('| A | B |', '|---|---|', '| ' + ('x' * 200) + ' | y |')
            $out = @(Format-GenAITable -Rows $rows -Width 30)
            $out[0].Text.Length | Should -BeLessOrEqual 30
            (($out | ForEach-Object Text) -join '') | Should -Match ([char]0x2026)  # ellipsis present
        }
    }
    It 'falls back to ASCII borders with -Ascii' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60 -Ascii)
            $out[0].Text | Should -Match '^\+'
            ($out | ForEach-Object Text) -join '' | Should -Not -Match '┌'
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.FormatTable.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not found.

- [ ] **Step 3: Write minimal implementation**

```powershell
# Private/Format-GenAITable.ps1
function Format-GenAITable {
    <#
    .SYNOPSIS
        Renders a markdown pipe-table block into bordered, width-fit segment-lines.
    .DESCRIPTION
        Pure. Takes the raw lines of a table block (header row, delimiter row, body rows), splits
        cells, fits column widths to -Width (ellipsis-truncating overflow, min 3 cols), and emits one
        segment-line per output row (top border, header, separator, body, bottom). Borders are
        DarkGray; the header row is White; body cells keep their inline-span colors
        (Get-GenAIInlineSegment). -Ascii uses + - | borders; -Mono drops cell colors (all Gray).
        Each returned line's Text is the plain concatenation of its Segments.
    .PARAMETER Rows
        Raw markdown lines of the table block.
    .PARAMETER Width
        Target maximum visible width.
    .PARAMETER Ascii
        Use ASCII borders instead of Unicode box-drawing.
    .PARAMETER Mono
        Render all text in Gray (no per-cell color).
    .EXAMPLE
        Format-GenAITable -Rows $block -Width 80
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string[]]$Rows = @(), [int]$Width = 80, [switch]$Ascii, [switch]$Mono)

    $bColor = 'DarkGray'
    $g = if ($Ascii) {
        @{ TL='+'; TM='+'; TR='+'; ML='+'; MM='+'; MR='+'; BL='+'; BM='+'; BR='+'; H='-'; V='|' }
    } else {
        @{ TL=[char]0x250C; TM=[char]0x252C; TR=[char]0x2510; ML=[char]0x251C; MM=[char]0x253C; MR=[char]0x2524; BL=[char]0x2514; BM=[char]0x2534; BR=[char]0x2518; H=[char]0x2500; V=[char]0x2502 }
    }

    $splitCells = {
        param($line)
        $s = ([string]$line).Trim()
        if ($s.StartsWith('|')) { $s = $s.Substring(1) }
        if ($s.EndsWith('|')) { $s = $s.Substring(0, [Math]::Max(0, $s.Length - 1)) }
        @($s -split '\|' | ForEach-Object { $_.Trim() })
    }
    $plainOf = { param($t) ((@(Get-GenAIInlineSegment -Line ([string]$t) -BaseColor 'Gray') | ForEach-Object Text) -join '') }

    # Split into header + body, dropping the delimiter row.
    $headerCells = $null; $body = @()
    foreach ($r in $Rows) {
        if ((Test-GenAITableRow -Line $r) -eq 'Delimiter') { continue }
        $cells = & $splitCells $r
        if ($null -eq $headerCells) { $headerCells = $cells } else { $body += , $cells }
    }
    if ($null -eq $headerCells) { return @() }

    $colCount = $headerCells.Count
    foreach ($d in $body) { if ($d.Count -gt $colCount) { $colCount = $d.Count } }
    $padCells = { param($c) $o = @(); for ($i = 0; $i -lt $colCount; $i++) { $o += (if ($i -lt $c.Count) { [string]$c[$i] } else { '' }) }; , $o }
    $header = & $padCells $headerCells
    $bodyRows = @($body | ForEach-Object { & $padCells $_ })

    # Natural widths from display (marker-stripped) text.
    $widths = @(); for ($i = 0; $i -lt $colCount; $i++) { $widths += 0 }
    foreach ($row in (@(, $header) + $bodyRows)) {
        for ($i = 0; $i -lt $colCount; $i++) { $len = (& $plainOf $row[$i]).Length; if ($len -gt $widths[$i]) { $widths[$i] = $len } }
    }
    # Fit to width: overhead = borders+padding = 3*colCount + 1.
    $avail = [Math]::Max($colCount * 3, $Width - (3 * $colCount + 1))
    $sum = ($widths | Measure-Object -Sum).Sum
    if ($sum -gt $avail) {
        for ($i = 0; $i -lt $colCount; $i++) { $widths[$i] = [Math]::Max(3, [int][Math]::Floor($avail * $widths[$i] / [Math]::Max(1, $sum))) }
    }

    # Cell -> segments of exactly width w (padded), preserving color when it fits; truncate to plain.
    $cellSegs = {
        param($txt, $w, $forceColor)
        $plain = & $plainOf $txt
        if ($plain.Length -gt $w) {
            $trunc = if ($w -le 1) { $plain.Substring(0, $w) } else { $plain.Substring(0, $w - 1) + [char]0x2026 }
            return @(@{ Text = $trunc; Color = ($forceColor ?? 'Gray') })
        }
        $segs = if ($Mono) {
            @(@{ Text = $plain; Color = 'Gray' })
        } elseif ($forceColor) {
            @(@{ Text = $plain; Color = $forceColor })
        } else {
            @(Get-GenAIInlineSegment -Line ([string]$txt) -BaseColor 'Gray')
        }
        $padLen = $w - $plain.Length
        if ($padLen -gt 0) { $segs = @($segs) + @{ Text = (' ' * $padLen); Color = $bColor } }
        return @($segs)
    }

    $mkBorder = { param($l, $m, $r) $segText = [string]$l; for ($i = 0; $i -lt $colCount; $i++) { $segText += ([string]$g.H * ($widths[$i] + 2)); if ($i -lt $colCount - 1) { $segText += [string]$m } }; $segText += [string]$r; @{ Text = $segText; Color = $bColor; Segments = @(@{ Text = $segText; Color = $bColor }) } }
    $mkRow = {
        param($cells, $forceColor)
        $segs = [System.Collections.Generic.List[hashtable]]::new()
        $segs.Add(@{ Text = [string]$g.V; Color = $bColor })
        for ($i = 0; $i -lt $colCount; $i++) {
            $segs.Add(@{ Text = ' '; Color = $bColor })
            foreach ($cs in (& $cellSegs $cells[$i] $widths[$i] $forceColor)) { $segs.Add($cs) }
            $segs.Add(@{ Text = ' '; Color = $bColor })
            $segs.Add(@{ Text = [string]$g.V; Color = $bColor })
        }
        $plain = ($segs | ForEach-Object Text) -join ''
        @{ Text = $plain; Color = $bColor; Segments = $segs.ToArray() }
    }

    $out = [System.Collections.Generic.List[hashtable]]::new()
    $out.Add((& $mkBorder $g.TL $g.TM $g.TR))
    $out.Add((& $mkRow $header (if ($Mono) { 'Gray' } else { 'White' })))
    $out.Add((& $mkBorder $g.ML $g.MM $g.MR))
    foreach ($r in $bodyRows) { $out.Add((& $mkRow $r $null)) }
    $out.Add((& $mkBorder $g.BL $g.BM $g.BR))
    return $out.ToArray()
}
```

- [ ] **Step 4: Run tests to verify they pass** — run the file from Step 2 (PASS, all 6). Then lint (0 Errors). If the equal-width test fails, the likely cause is the border `H`-run length vs the content-row cell width (`widths[i] + 2` padding) — make both use `widths[i] + 2` consistently; fix and re-run.

- [ ] **Step 5: Commit**

```
git add Private/Format-GenAITable.ps1 tests/Private.FormatTable.Tests.ps1
git commit -m "feat: Format-GenAITable - bordered, width-fit tables with colored cells"
```

---

### Task 4: `Add-GenAITuiLine` accepts an optional `-Segments`

**Files:**
- Modify: `Private/Add-GenAITuiLine.ps1`
- Test: `tests/Private.TuiAddLine.Tests.ps1` (create)

**Interfaces:**
- Consumes: nothing new.
- Produces: `Add-GenAITuiLine -State <hashtable> -Text <string> -Color <string> [-Segments <array>]` — stores `Segments` on the appended line when provided.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.TuiAddLine.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Add-GenAITuiLine segments' {
    It 'stores Segments on the appended line when given' {
        InModuleScope PowerGenAI {
            $st = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0; Width = 40
                     Selection = @{ Active = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }; NewWhileScrolled = 0 }
            $segs = @(@{ Text = 'ab'; Color = 'Cyan' }, @{ Text = 'cd'; Color = 'Gray' })
            Add-GenAITuiLine -State $st -Text 'abcd' -Color 'Gray' -Segments $segs
            $st.Lines[0].Text | Should -Be 'abcd'
            @($st.Lines[0].Segments).Count | Should -Be 2
        }
    }
    It 'omits Segments when not provided (back-compat)' {
        InModuleScope PowerGenAI {
            $st = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0; Width = 40
                     Selection = @{ Active = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }; NewWhileScrolled = 0 }
            Add-GenAITuiLine -State $st -Text 'plain' -Color 'Gray'
            $st.Lines[0].ContainsKey('Segments') | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiAddLine.Tests.ps1 -Output Detailed"`
Expected: FAIL — `-Segments` not a parameter / Segments not stored.

- [ ] **Step 3: Modify the implementation**

In `Private/Add-GenAITuiLine.ps1`, add the parameter and conditional store. Change the param block:

```powershell
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [AllowEmptyString()][string]$Text = '',
        [string]$Color = 'Gray',
        [object[]]$Segments = $null
    )
```

Replace the append line `$State.Lines.Add(@{ Text = $Text; Color = $Color })` with:

```powershell
    $line = @{ Text = $Text; Color = $Color }
    if ($Segments) { $line.Segments = @($Segments) }
    $State.Lines.Add($line)
```

- [ ] **Step 4: Run tests to verify they pass** — run the file from Step 2 (PASS), then run the existing `tests/Private.TuiVisualHelpers.Tests.ps1` and any Add-GenAITuiLine coverage to confirm no regression. Lint (0 Errors).

- [ ] **Step 5: Commit**

```
git add Private/Add-GenAITuiLine.ps1 tests/Private.TuiAddLine.Tests.ps1
git commit -m "feat: Add-GenAITuiLine accepts optional -Segments"
```

---

### Task 5: `ConvertTo-GenAITuiVisualLine` — segment-aware wrapping

**Files:**
- Modify: `Private/ConvertTo-GenAITuiVisualLine.ps1`
- Test: `tests/Private.TuiVisualLines.Tests.ps1` (append to existing)

**Interfaces:**
- Consumes: lines that may carry `Segments`.
- Produces: each visual row keeps `LineIndex; CharStart; Length; Text; Color` and, when the source line had `Segments`, also `Segments` — the slice of segments covering `[CharStart, CharStart+Length)`, with the boundary segments split so the row's segment texts concatenate to the row's `Text`.

- [ ] **Step 1: Write the failing test (append to the existing Describe file)**

```powershell
Describe 'ConvertTo-GenAITuiVisualLine segments' {
    It 'slices segments per visual row preserving the plain-text invariant' {
        InModuleScope PowerGenAI {
            $segs = @(@{ Text = 'abcd'; Color = 'Cyan' }, @{ Text = 'efgh'; Color = 'Gray' })
            $lines = @(@{ Text = 'abcdefgh'; Color = 'Gray'; Segments = $segs })
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 5)
            $rows.Count | Should -Be 2
            (($rows[0].Segments | ForEach-Object Text) -join '') | Should -Be $rows[0].Text   # 'abcde'
            (($rows[1].Segments | ForEach-Object Text) -join '') | Should -Be $rows[1].Text   # 'fgh'
            $rows[0].Text | Should -Be 'abcde'
            $rows[1].Text | Should -Be 'fgh'
        }
    }
    It 'leaves rows from a no-Segments line without a Segments field (back-compat)' {
        InModuleScope PowerGenAI {
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines @(@{ Text = 'hello'; Color = 'Gray' }) -Width 80)
            $rows[0].ContainsKey('Segments') | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiVisualLines.Tests.ps1 -Output Detailed"`
Expected: FAIL — rows have no `Segments`.

- [ ] **Step 3: Modify the implementation**

In `ConvertTo-GenAITuiVisualLine`, add a pure inner slicer and attach segments per row. Replace the body of the `for ($i …)` loop with:

```powershell
        $text = [string]$Lines[$i].Text
        $color = [string]$Lines[$i].Color
        $segs = $Lines[$i].Segments
        $sliceSegs = {
            param($start, $len)
            $acc = [System.Collections.Generic.List[hashtable]]::new()
            $end = $start + $len
            $cur = 0
            foreach ($s in @($segs)) {
                $sText = [string]$s.Text; $sLen = $sText.Length
                $sStart = $cur; $sEnd = $cur + $sLen; $cur = $sEnd
                if ($sEnd -le $start -or $sStart -ge $end) { continue }
                $from = [Math]::Max($start, $sStart) - $sStart
                $to = [Math]::Min($end, $sEnd) - $sStart
                $acc.Add(@{ Text = $sText.Substring($from, $to - $from); Color = [string]$s.Color })
            }
            $acc.ToArray()
        }
        if ($text.Length -eq 0) {
            $row = @{ LineIndex = $i; CharStart = 0; Length = 0; Text = ''; Color = $color }
            if ($segs) { $row.Segments = @() }
            $rows.Add($row)
            continue
        }
        $pos = 0
        while ($pos -lt $text.Length) {
            $len = [Math]::Min($Width, $text.Length - $pos)
            $row = @{ LineIndex = $i; CharStart = $pos; Length = $len; Text = $text.Substring($pos, $len); Color = $color }
            if ($segs) { $row.Segments = & $sliceSegs $pos $len }
            $rows.Add($row)
            $pos += $len
        }
```

- [ ] **Step 4: Run tests to verify they pass** — run the file from Step 2 (PASS incl. existing tests in that file), then lint (0 Errors).

- [ ] **Step 5: Commit**

```
git add Private/ConvertTo-GenAITuiVisualLine.ps1 tests/Private.TuiVisualLines.Tests.ps1
git commit -m "feat: segment-aware wrapping in ConvertTo-GenAITuiVisualLine"
```

---

### Task 6: `Format-GenAISegmentRow` + `Get-GenAITuiFrame` segmented render

**Files:**
- Create: `Private/Format-GenAISegmentRow.ps1`
- Modify: `Private/Get-GenAITuiFrame.ps1` (viewport row loop, lines ~79-101)
- Test: `tests/Private.SegmentRow.Tests.ps1` (create) + append to `tests/Private.TuiFrame.Tests.ps1`

**Interfaces:**
- Consumes: a visual row's `Segments`, the frame `$colorMap`.
- Produces: `Format-GenAISegmentRow -Segments <array> -Width <int> -ColorMap <hashtable> [-SelStart <int>] [-SelEnd <int>] -> <string>` — an ANSI string of exactly `Width` visible chars: per-segment colors, with `[SelStart,SelEnd)` (row-local plain offsets) in inverse video, ending in reset.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.SegmentRow.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAISegmentRow' {
    BeforeAll {
        $script:cm = @{ Gray = 37; Cyan = 96; White = 97; DarkGray = 90 }
    }
    It 'emits the visible text padded to Width with per-segment colors' {
        InModuleScope PowerGenAI -Parameters @{ Cm = $script:cm } {
            param($Cm)
            $e = [char]27
            $segs = @(@{ Text = 'ab'; Color = 'Cyan' }, @{ Text = 'cd'; Color = 'Gray' })
            $s = Format-GenAISegmentRow -Segments $segs -Width 8 -ColorMap $Cm
            ($s -replace "$e\[[0-9;]*m", '') | Should -Be 'abcd    '   # padded to 8
            $s | Should -Match "$e\[96m"   # cyan present
        }
    }
    It 'truncates to Width' {
        InModuleScope PowerGenAI -Parameters @{ Cm = $script:cm } {
            param($Cm)
            $e = [char]27
            $segs = @(@{ Text = 'abcdefghij'; Color = 'Gray' })
            $s = Format-GenAISegmentRow -Segments $segs -Width 4 -ColorMap $Cm
            ($s -replace "$e\[[0-9;]*m", '') | Should -Be 'abcd'
        }
    }
    It 'applies inverse video over the selection range' {
        InModuleScope PowerGenAI -Parameters @{ Cm = $script:cm } {
            param($Cm)
            $e = [char]27
            $segs = @(@{ Text = 'abcd'; Color = 'Gray' })
            $s = Format-GenAISegmentRow -Segments $segs -Width 4 -ColorMap $Cm -SelStart 1 -SelEnd 3
            $s | Should -Match "$e\[7m"
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SegmentRow.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not found.

- [ ] **Step 3: Write the helper**

```powershell
# Private/Format-GenAISegmentRow.ps1
function Format-GenAISegmentRow {
    <#
    .SYNOPSIS
        Renders a list of colored segments into a fixed-width ANSI row, with optional selection.
    .DESCRIPTION
        Pure. Builds an exactly-Width visible-character ANSI string: each column takes its color from
        the segment covering it (space padding beyond the text uses Gray), and columns in the
        half-open [SelStart, SelEnd) range (row-local plain offsets) are rendered in inverse video.
        Adjacent columns with the same (color, selected) state are coalesced into one escape run. The
        string ends with a reset. Color codes come from ColorMap (name -> SGR int).
    .PARAMETER Segments
        The row's segments (@{ Text; Color }).
    .PARAMETER Width
        Exact visible width of the output.
    .PARAMETER ColorMap
        Hashtable mapping color name -> SGR code (e.g. Gray=37).
    .PARAMETER SelStart
        Inclusive start of the selected range (row-local). -1/absent disables selection.
    .PARAMETER SelEnd
        Exclusive end of the selected range (row-local).
    .EXAMPLE
        Format-GenAISegmentRow -Segments $segs -Width 80 -ColorMap $cm
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([object[]]$Segments = @(), [int]$Width = 0, [hashtable]$ColorMap = @{}, [int]$SelStart = -1, [int]$SelEnd = -1)

    $e = [char]27
    # Expand segments to a per-column (char, color) array, then pad with spaces to Width.
    $chars = [System.Collections.Generic.List[char]]::new()
    $cols = [System.Collections.Generic.List[string]]::new()
    foreach ($s in @($Segments)) {
        $t = [string]$s.Text; $col = [string]$s.Color
        foreach ($ch in $t.ToCharArray()) { if ($chars.Count -ge $Width) { break }; $chars.Add($ch); $cols.Add($col) }
        if ($chars.Count -ge $Width) { break }
    }
    while ($chars.Count -lt $Width) { $chars.Add(' '); $cols.Add('Gray') }

    $sb = [System.Text.StringBuilder]::new()
    $i = 0
    while ($i -lt $Width) {
        $color = $cols[$i]
        $sel = ($SelStart -ge 0 -and $i -ge $SelStart -and $i -lt $SelEnd)
        $j = $i + 1
        while ($j -lt $Width -and $cols[$j] -eq $color -and (($SelStart -ge 0 -and $j -ge $SelStart -and $j -lt $SelEnd) -eq $sel)) { $j++ }
        $code = $ColorMap[$color]; if (-not $code) { $code = 37 }
        [void]$sb.Append("$e[" + $code + 'm')
        if ($sel) { [void]$sb.Append("$e[7m") }
        for ($k = $i; $k -lt $j; $k++) { [void]$sb.Append($chars[$k]) }
        if ($sel) { [void]$sb.Append("$e[27m") }
        $i = $j
    }
    [void]$sb.Append("$e[0m")
    return $sb.ToString()
}
```

- [ ] **Step 4: Run the helper test to verify it passes** — run the file from Step 2 (PASS). Lint (0 Errors).

- [ ] **Step 5: Wire it into `Get-GenAITuiFrame` and add a frame test**

In `Get-GenAITuiFrame.ps1`, inside the viewport loop, branch on `$row.Segments` BEFORE the existing single-color render. Replace the row-emit logic so that:

```powershell
        # (after computing $plain = & $padRow ([string]$row.Text) and selection $sStart/$sEnd as today)
        if ($row.Segments) {
            $selS = -1; $selE = -1
            if ($selA -and $li -ge $selA.Line -and $li -le $selB.Line -and $sEnd -gt $sStart) {
                $selS = $sStart - $rowStart; $selE = $sEnd - $rowStart
            }
            $rows.Add((Format-GenAISegmentRow -Segments $row.Segments -Width $W -ColorMap $colorMap -SelStart $selS -SelEnd $selE))
            continue
        }
        # ... existing single-color + selection path unchanged ...
```

Append a frame test to `tests/Private.TuiFrame.Tests.ps1`:

```powershell
Describe 'Get-GenAITuiFrame segmented rows' {
    It 'renders a segmented line with multiple colors and keeps Height rows' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $st.Lines.Add(@{ Text = 'hi code'; Color = 'Gray'; Segments = @(@{ Text='hi '; Color='Gray' }, @{ Text='code'; Color='Cyan' }) })
            $f = Get-GenAITuiFrame -State $st
            $f.Rows.Count | Should -Be 10
            $e = [char]27
            ($f.Rows -join "`n") | Should -Match "$e\[96m"   # cyan segment rendered
        }
    }
}
```

- [ ] **Step 6: Run frame tests to verify pass + no regression** — run `tests/Private.TuiFrame.Tests.ps1` (all PASS, including the pre-existing single-color and selection tests). Lint `Get-GenAITuiFrame.ps1` and `Format-GenAISegmentRow.ps1` (0 Errors).

- [ ] **Step 7: Commit**

```
git add Private/Format-GenAISegmentRow.ps1 Private/Get-GenAITuiFrame.ps1 tests/Private.SegmentRow.Tests.ps1 tests/Private.TuiFrame.Tests.ps1
git commit -m "feat: render segmented rows in the TUI frame (Format-GenAISegmentRow)"
```

---

### Task 7: `ConvertTo-GenAIStreamLine` — emit segments + buffer table blocks

**Files:**
- Modify: `Private/ConvertTo-GenAIStreamLine.ps1`
- Test: `tests/Private.ConvertToGenAIStreamLine.Tests.ps1` (append)

**Interfaces:**
- Consumes: `Get-GenAIInlineSegment` (T1), `Test-GenAITableRow` (T2), `Format-GenAITable` (T3).
- Produces: same return shape `@{ State; Lines = @( @{ Text; Color; Segments? } ) }`. Paragraph lines now carry `Segments` (inline-parsed; base color from `Get-GenAILineColor`). Consecutive table rows are buffered in `State.Table` and emitted as bordered segment-lines when the block ends (a non-table line, or `-Flush`). `State` gains `Table` (the buffered raw rows or `$null`) and keeps `Buf`, `InCode`.

- [ ] **Step 1: Write the failing test (append)**

```powershell
Describe 'ConvertTo-GenAIStreamLine segments & tables' {
    It 'attaches inline segments to a paragraph line' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text "see `Get-Date` ok`n"
            $r.Lines[0].Segments | Should -Not -BeNullOrEmpty
            ($r.Lines[0].Segments | Where-Object Color -eq 'Cyan').Text | Should -Be 'Get-Date'
        }
    }
    It 'buffers a table block and emits bordered lines when it closes' {
        InModuleScope PowerGenAI {
            $txt = "| A | B |`n| --- | --- |`n| 1 | 2 |`n`n"   # blank line closes the table
            $r = ConvertTo-GenAIStreamLine -State $null -Text $txt
            $tableLines = @($r.Lines | Where-Object { $_.Text -match '┌|│|└' })
            $tableLines.Count | Should -BeGreaterThan 0
            ($r.Lines | ForEach-Object Text) -join "`n" | Should -Match 'A'
        }
    }
    It 'emits a buffered table on Flush at end of stream' {
        InModuleScope PowerGenAI {
            $r1 = ConvertTo-GenAIStreamLine -State $null -Text "| A | B |`n| --- | --- |`n| 1 | 2 |`n"
            $r2 = ConvertTo-GenAIStreamLine -State $r1.State -Flush
            ($r2.Lines | ForEach-Object Text) -join '' | Should -Match '└'  # bottom border emitted on flush
        }
    }
    It 'does not treat ordinary text as a table' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text "just text`n"
            ($r.Lines | ForEach-Object Text) -join '' | Should -Not -Match '┌'
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ConvertToGenAIStreamLine.Tests.ps1 -Output Detailed"`
Expected: FAIL — no `Segments`, no table buffering.

- [ ] **Step 3: Modify the reducer**

Rewrite the body so each completed line is routed through a small table state machine. Initialize `Table` in state and add helpers. Replace the function body after the param block with:

```powershell
    if (-not $State) { $State = @{ Buf = ''; InCode = $false; Table = $null } }
    $buf = [string]$State.Buf + $Text
    $inCode = [bool]$State.InCode
    $table = $State.Table   # $null, or a List[string] of buffered raw rows
    $width = if ($script:genAITuiState -and $script:genAITuiState.Width) { [Math]::Max(20, [int]$script:genAITuiState.Width) } else { 80 }
    $ascii = -not (Test-GenAIColorSupported)
    $lines = [System.Collections.Generic.List[hashtable]]::new()

    $flushTable = {
        if ($table -and $table.Count -gt 0) {
            foreach ($tl in @(Format-GenAITable -Rows $table.ToArray() -Width $width -Ascii:$ascii -Mono:$ascii)) { $lines.Add($tl) }
        }
        $script:__tbl = $null
    }
    $emitLine = {
        param($line)
        # Code fences never participate in tables.
        $col = Get-GenAILineColor -Line $line -InCodeBlock $inCode
        $isFence = $line.StartsWith([string]([char]96) * 3)
        $kind = if ($inCode -or $isFence) { 'None' } else { Test-GenAITableRow -Line $line }

        if ($table) {
            if ($kind -eq 'Pipe' -or $kind -eq 'Delimiter') { $table.Add($line); return }
            & $flushTable; $table = $null
        }
        if (-not $table -and $kind -eq 'Pipe') {
            # Tentatively start a table; confirmed only if the NEXT line is a delimiter, but we cannot
            # look ahead across chunks, so buffer the pipe row and decide on the following line.
            $table = [System.Collections.Generic.List[string]]::new(); $table.Add($line); return
        }
        # Not a table line: normal paragraph/code line with inline segments.
        $segs = @(Get-GenAIInlineSegment -Line $line -BaseColor ([string]$col.Color) -InCodeBlock:$inCode)
        $lines.Add(@{ Text = $line; Color = [string]$col.Color; Segments = $segs })
        $inCode = [bool]$col.InCodeBlock
    }
```

Then keep the line-splitting loop but call `& $emitLine $line` for each completed line, and on `-Flush` first emit any trailing partial line, then flush a pending table. **Important correction to the tentative-start logic:** a single buffered pipe row whose follower is *not* a delimiter must be emitted as a normal line, not a table. Implement that in the `if ($table)` branch: when the buffered table has exactly one row and the new line is not a delimiter, emit the buffered row as a normal paragraph line (re-run it through the non-table path) before handling the current line.

Concretely, the loop becomes:

```powershell
    while ($buf.Contains("`n")) {
        $nl = $buf.IndexOf("`n"); $line = $buf.Substring(0, $nl).TrimEnd("`r"); $buf = $buf.Substring($nl + 1)
        & $emitLine $line
    }
    if ($Flush) {
        if ($buf.Length -gt 0) { & $emitLine $buf; $buf = '' }
        if ($table) { & $flushTable; $table = $null }
    }
    return @{ State = @{ Buf = $buf; InCode = $inCode; Table = $table }; Lines = $lines.ToArray() }
```

And refine `$emitLine`'s "single buffered pipe, non-delimiter follower" case so a lone `| not a table |` line still renders (as a normal segmented line). Write that branch explicitly:

```powershell
        if ($table) {
            if ($kind -eq 'Delimiter') { $table.Add($line); return }
            if ($kind -eq 'Pipe' -and $table.Count -ge 2) { $table.Add($line); return }  # already a confirmed table
            if ($table.Count -eq 1) {
                # The buffered pipe row was NOT followed by a delimiter -> it is ordinary text.
                $prev = $table[0]; $table = $null
                $pcol = Get-GenAILineColor -Line $prev -InCodeBlock $inCode
                $lines.Add(@{ Text = $prev; Color = [string]$pcol.Color; Segments = @(Get-GenAIInlineSegment -Line $prev -BaseColor ([string]$pcol.Color)) })
                $inCode = [bool]$pcol.InCodeBlock
                # fall through to handle the current line normally below
            } else {
                & $flushTable; $table = $null
            }
        }
```

> Note: because `$table` is captured by the scriptblock closure, assign it back via the enclosing scope. If closure mutation of `$table` proves unreliable in pwsh, hold the table buffer in `$script:` scope for the duration of the call (set to `$null` at entry) and read it back at return — keep the public contract (`State.Table`) identical. Use whichever the tests prove correct in Step 4.

- [ ] **Step 4: Run tests to verify they pass** — run the file from Step 2 (PASS, including the pre-existing line/fence tests). If closure mutation of `$table` misbehaves, switch the buffer to `$script:` scope as noted, re-run. Lint (0 Errors).

- [ ] **Step 5: Commit**

```
git add Private/ConvertTo-GenAIStreamLine.ps1 tests/Private.ConvertToGenAIStreamLine.Tests.ps1
git commit -m "feat: stream reducer emits inline segments and buffers/render tables"
```

---

### Task 8: `Format-AIResponse` — classic segment render + tables

**Files:**
- Modify: `Private/Format-AIResponse.ps1`
- Test: `tests/Private.FormatAIResponse.Tests.ps1` (append)

**Interfaces:**
- Consumes: `ConvertTo-GenAIStreamLine` (T7) as the single formatter, OR `Get-GenAIInlineSegment` + `Format-GenAITable` directly.
- Produces: classic (`Write-Host`) rendering that colors inline spans per segment and renders tables bordered. No return value.

- [ ] **Step 1: Write the failing test (append)**

```powershell
Describe 'Format-AIResponse segments' {
    It 'writes inline code in its own color (segment-by-segment)' {
        InModuleScope PowerGenAI {
            $script:calls = @()
            Mock Write-Host { $script:calls += @{ Object = $Object; Color = $ForegroundColor } }
            Format-AIResponse -Text "use `Get-Date` now"
            ($script:calls | Where-Object { $_.Color -eq 'Cyan' -and $_.Object -eq 'Get-Date' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'renders a markdown table with borders' {
        InModuleScope PowerGenAI {
            $script:txt = ''
            Mock Write-Host { $script:txt += [string]$Object }
            Format-AIResponse -Text "| A | B |`n| --- | --- |`n| 1 | 2 |"
            $script:txt | Should -Match '┌'   # top-left border drawn
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.FormatAIResponse.Tests.ps1 -Output Detailed"`
Expected: FAIL — current Format-AIResponse writes whole lines in one color and raw table text.

- [ ] **Step 3: Modify the implementation**

Reuse the stream reducer as the single source of truth, then print each emitted line segment-by-segment:

```powershell
    param ([string]$Text)
    $r = ConvertTo-GenAIStreamLine -State $null -Text ($Text + "`n")
    $end = ConvertTo-GenAIStreamLine -State $r.State -Flush
    $allLines = @($r.Lines) + @($end.Lines)
    foreach ($line in $allLines) {
        if ($line.Segments) {
            foreach ($seg in @($line.Segments)) { Write-Host -NoNewline ([string]$seg.Text) -ForegroundColor ([string]$seg.Color) }
            Write-Host ''
        } else {
            Write-Host ([string]$line.Text) -ForegroundColor ([string]$line.Color)
        }
    }
    Write-Host ''
```

- [ ] **Step 4: Run tests to verify they pass** — run the file from Step 2 (PASS, including pre-existing Format-AIResponse tests; update any that assumed whole-line single-color writes — a colorized inline span is now a separate `Write-Host -NoNewline` call). Lint (0 Errors).

- [ ] **Step 5: Commit**

```
git add Private/Format-AIResponse.ps1 tests/Private.FormatAIResponse.Tests.ps1
git commit -m "feat: classic Format-AIResponse renders segments and tables"
```

---

### Task 9: Full-suite verification + docs

**Files:**
- Modify: `docs/ui-target.md` (mark items #1/#2 done), `docs/claude-code-parity.md` (note tables/inline color shipped)

- [ ] **Step 1: Run the whole suite + lint**

Run: `pwsh -NoProfile -File ./build.ps1 -Task Lint` (0 Errors) then `pwsh -NoProfile -File ./build.ps1 -Task Test` (all green; the count should exceed the prior 569 by the new tests).

- [ ] **Step 2: Update docs**

In `docs/ui-target.md`, mark "Box-drawing bordered tables" and "Status-glyph cells with semantic color" as implemented (date 2026-06-18), referencing `Format-GenAITable` / `Get-GenAIInlineSegment` / `Format-GenAISegmentRow`. In `docs/claude-code-parity.md` §6, change the bordered-tables / inline-span line to ✅.

- [ ] **Step 3: Commit**

```
git add docs/ui-target.md docs/claude-code-parity.md
git commit -m "docs: mark bordered tables + inline-span color shipped"
```

---

## Self-Review notes (author)

- **Spec coverage:** segment model (T4/T5/T6), inline spans (T1), tables (T2/T3), streaming buffer (T7), classic (T8), selection/copy correctness (T5 keeps plain offsets; T6 selection range), degradation (T3 `-Ascii`/`-Mono`, driven by `Test-GenAIColorSupported` in T7), testing (each task), backward-compat (explicit no-`Segments` regression tests in T4/T5/T6). Covered.
- **Known risk to watch in execution:** T7 closure/`$script:` scoping of the table buffer, and the T3 equal-width invariant (border H-runs must equal `width+2` per column). Both have explicit mitigations in-step.
- **Type consistency:** segment shape `@{ Text; Color }` and the optional line/row field name `Segments` are used identically across T1, T3, T4, T5, T6, T7, T8. `Format-GenAISegmentRow` selection params are row-local plain offsets, matching what T6 computes from the existing `$sStart/$sEnd`.

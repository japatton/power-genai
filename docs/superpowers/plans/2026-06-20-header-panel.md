# Framed TUI Header Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the 3-row loose TUI header with a 6-row framed panel — outer border, inner box around the Sixel logo, wordmark + live HH:mm clock in the titlebar, info reflowed beside the logo.

**Architecture:** A pure `Format-GenAITuiHeaderPanel` builds the 6 header rows; the header height is centralized in `Get-GenAITuiHeaderHeight` (=6) so the 3→6 shift threads through the frame, the event mapper, and the reducer via one constant. The Sixel rescales to 2 rows and repositions inside the box; a minute-resolution clock refreshes on an idle tick.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** New helpers in `Private/`. Pure helpers take values and return values; no `Get-Date`/I/O inside them (the panel takes `Header.Clock`; the clock string is set impurely upstream).
- **Header height = 6**, sourced from `Get-GenAITuiHeaderHeight`; every geometry consumer derives from it (no scattered literals). Frame `viewH = H - 6 - 2`; event `viewTop = 6 + 1 = 7`.
- **Clock = `HH:mm`** (24h), live once per minute via an idle tick; no per-keystroke repaint.
- **Reuse existing theme roles:** `separator` (borders), `header-title` (wordmark/mascot), `header-meta` (clock + info); battery keeps its level role. No new theme colors.
- **Box-drawing chars:** `┌ ─ ┐ │ └ ┘`. Each header row is exactly `Width` visible chars (ANSI excluded), matching the frame's row contract.
- **Fallbacks:** no Sixel (`LogoCols=0`) → ASCII `[~_~]`/`/|_|\` inside the box; narrow (`Width<50` or no room) → single-line title padded to 6 rows (fixed geometry); no color → plain (existing gating).
- **Scope: TUI header only.** Do NOT touch the static startup banner (`Show-GenAIBanner`/`Format-GenAIBanner`).
- **Tests never hit the network/host.** Pester 5, `InModuleScope PowerGenAI`. The Sixel/console layer and the loop tick are CI-untested glue.
- **Lint:** `Invoke-ScriptAnalyzer -Path ./<file> -Settings ./PSScriptAnalyzerSettings.psd1` → 0 Errors.
- **One commit per task**, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
  `git add` impl + test files; verify `git show --stat HEAD`.
- Run one test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`

## File Structure

- `Private/Get-GenAITuiHeaderHeight.ps1` (create) — the single header-height constant (6).
- `Private/Format-GenAITuiHeaderPanel.ps1` (create) — pure 6-row panel renderer.
- `Private/Get-GenAITuiFrame.ps1` (modify) — emit the panel for header rows; `viewH` via the constant.
- `Private/Convert-GenAITuiEvent.ps1` (modify) — mouse `viewTop` via the constant.
- `Private/Update-GenAITuiState.ps1` (modify) — `viewH` via the constant.
- `Private/Get-GenAITuiLogo.ps1` + `Private/Show-GenAITuiLogo.ps1` (modify) — Sixel rescale (2 rows) + reposition inside the box.
- `Private/Update-GenAITuiHeader.ps1` (modify) — set `Header.Clock`.
- `Private/Invoke-GenAITuiLoop.ps1` (modify) — `Header.Clock=''` init + idle-tick repaint on minute rollover.
- Tests: `tests/Private.TuiHeaderHeight.Tests.ps1` (new), `tests/Private.HeaderPanel.Tests.ps1` (new); updates to `tests/Private.TuiFrame.Tests.ps1`, `tests/Private.TuiEvents.Tests.ps1`, `tests/Private.TuiState.Tests.ps1`, `tests/Private.TuiHeader.Tests.ps1`, and any other geometry-dependent TUI test (e.g. `tests/Private.TuiSelection.Tests.ps1`, `tests/Private.TuiStateShadow.Tests.ps1`) flagged by the suite.

---

### Task 1: `Get-GenAITuiHeaderHeight` (header-height constant)

**Files:**
- Create: `Private/Get-GenAITuiHeaderHeight.ps1`
- Test: `tests/Private.TuiHeaderHeight.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAITuiHeaderHeight -> [int]` (returns `6`). The single source of the header's row count; the frame, event mapper, and reducer all derive viewport offsets from it.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.TuiHeaderHeight.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiHeaderHeight' {
    It 'returns the framed-panel header height (6)' {
        InModuleScope PowerGenAI { Get-GenAITuiHeaderHeight | Should -Be 6 }
    }
}
```

- [ ] **Step 2: Run → FAIL** ("not recognized").

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiHeaderHeight.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Implement**

```powershell
# Private/Get-GenAITuiHeaderHeight.ps1
function Get-GenAITuiHeaderHeight {
    <#
    .SYNOPSIS
        The TUI header's fixed row count (the framed panel).
    .DESCRIPTION
        Pure constant. The header is a 6-row framed panel; the frame emits this many header rows and
        the viewport/event/reducer geometry all derive from it (viewport height = H - height - 2;
        first viewport screen row = height + 1). Centralized so the layout has one source of truth.
    .EXAMPLE
        $hh = Get-GenAITuiHeaderHeight   # 6
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param()
    return 6
}
```

- [ ] **Step 4: Run → PASS.** Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiHeaderHeight.ps1 tests/Private.TuiHeaderHeight.Tests.ps1
git commit -m "feat: centralize TUI header height constant (6-row panel)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 2: `Format-GenAITuiHeaderPanel` (pure 6-row panel renderer)

**Files:**
- Create: `Private/Format-GenAITuiHeaderPanel.ps1`
- Test: `tests/Private.HeaderPanel.Tests.ps1`

**Interfaces:**
- Consumes: nothing (pure; reads only its params).
- Produces: `Format-GenAITuiHeaderPanel -Header <hashtable> -Width <int> [-ColorMap <hashtable>] [-LogoCols <int>] -> string[]` — exactly 6 fully-rendered ANSI rows, each exactly `Width` visible chars. Row 0 = titlebar (`┌─ PowerGenAI v<ver> … <clock> ─┐`); rows 1–4 = outer sides + inner logo box (cols within `LogoCols`) + info on rows 2–3; row 5 = bottom border. `LogoCols=0` → ASCII mascot in the box. `Width<50` (or no room) → single-line title padded to 6 rows.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.HeaderPanel.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAITuiHeaderPanel' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:hp = @{ Version='2.0.0'; Model='opus-4-8'; StreamOn=$true; JsonMode='?'; Turns=3; Tokens=0; LastTurnSeconds=$null; BatteryText=''; BatteryRole=''; Clock='14:32' }
            $script:cm = @{ 'header-title'='96'; 'header-meta'='90'; 'separator'='90'; 'glyph-ok'='92'; 'notice-error'='91' }
        }
    }
    It 'returns exactly 6 rows each padded to the width' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $rows.Count | Should -Be 6
            $e = [char]27
            foreach ($r in $rows) { ($r -replace "$e\[[0-9;]*m", '').Length | Should -Be 70 }
        }
    }
    It 'puts the wordmark and clock in the titlebar with box corners' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $e = [char]27
            $r0 = $rows[0] -replace "$e\[[0-9;]*m", ''
            $r0 | Should -Match 'PowerGenAI v2\.0\.0'
            $r0 | Should -Match '14:32'
            $r0.Substring(0,1) | Should -Be ([char]0x250C)   # ┌
            $r0.Substring(69,1) | Should -Be ([char]0x2510)  # ┐
            ($rows[5] -replace "$e\[[0-9;]*m", '').Substring(0,1) | Should -Be ([char]0x2514)  # └
        }
    }
    It 'draws the inner logo box and the info beside it' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $e = [char]27
            $joined = ($rows | ForEach-Object { $_ -replace "$e\[[0-9;]*m", '' }) -join "`n"
            $joined | Should -Match ([char]0x250C + [char]0x2500)   # an inner ┌─ somewhere in rows 1..4
            $joined | Should -Match 'Model: opus-4-8'
            $joined | Should -Match 'turns 3'
        }
    }
    It 'colors the battery span with its level role' {
        InModuleScope PowerGenAI {
            $script:hp.Tokens = 1200; $script:hp.BatteryText = '87%'; $script:hp.BatteryRole = 'glyph-ok'
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $e = [char]27
            ($rows -join "`n") | Should -Match ([regex]::Escape("$e[92m") + '87%')
        }
    }
    It 'falls back to the ASCII mascot when LogoCols is 0' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 0)
            $e = [char]27
            (($rows | ForEach-Object { $_ -replace "$e\[[0-9;]*m", '' }) -join "`n") | Should -Match '\[~_~\]'
        }
    }
    It 'degrades to a single-line title (still 6 rows) when too narrow' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 40 -ColorMap $script:cm -LogoCols 10)
            $rows.Count | Should -Be 6
            $e = [char]27
            ($rows[0] -replace "$e\[[0-9;]*m", '') | Should -Match 'PowerGenAI'
            foreach ($r in $rows) { ($r -replace "$e\[[0-9;]*m", '').Length | Should -Be 40 }
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** ("not recognized").

- [ ] **Step 3: Implement**

```powershell
# Private/Format-GenAITuiHeaderPanel.ps1
function Format-GenAITuiHeaderPanel {
    <#
    .SYNOPSIS
        Renders the 6-row framed TUI header panel (bordered logo + titlebar clock + info).
    .DESCRIPTION
        Pure. Returns exactly 6 ANSI rows, each exactly -Width visible chars. Row 0 is the titlebar
        (outer top border with the wordmark left and Header.Clock right); rows 1-4 are the outer sides
        enclosing an inner box (LogoCols wide) that frames the Sixel logo, with the model/stream/JSON/
        turns/tokens/battery info reflowed onto the two middle rows beside it; row 5 is the bottom
        border. Borders use the 'separator' role, the wordmark/mascot 'header-title', info/clock
        'header-meta', and the battery span its own level role. When LogoCols is 0 (no Sixel) the inner
        box holds the [~_~] ASCII mascot. When the width is too small for the panel, all 6 rows degrade
        to a single-line title (padded) so the geometry stays fixed.
    .PARAMETER Header
        The TUI header state (Version, Model, StreamOn, JsonMode, Turns, Tokens, LastTurnSeconds,
        BatteryText, BatteryRole, Clock).
    .PARAMETER Width
        Total header width in visible columns.
    .PARAMETER ColorMap
        Role -> SGR code map.
    .PARAMETER LogoCols
        Inner-box width (columns reserved for the Sixel). 0 => ASCII mascot fallback.
    .EXAMPLE
        Format-GenAITuiHeaderPanel -Header $state.Header -Width 80 -ColorMap $map -LogoCols 10
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Header,
        [Parameter(Mandatory = $true)][int]$Width,
        [hashtable]$ColorMap = @{},
        [int]$LogoCols = 0
    )

    $e = [char]27
    $W = [Math]::Max(8, $Width)
    $wrap = { param([string]$role, [string]$t)
        $c = $ColorMap[$role]; if (-not $c) { $c = 37 }
        "$e[" + $c + 'm' + $t + "$e[0m"
    }
    $render = { param($segs) ($segs | ForEach-Object { & $wrap $_.R $_.T }) -join '' }
    $padPlain = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }

    $ver = [string]$Header.Version
    $wordmark = 'PowerGenAI v' + $ver
    $clock = [string]$Header.Clock
    $innerW = if ($LogoCols -gt 0) { $LogoCols } else { 9 }
    $infoW = $W - $innerW - 4

    $rows = [System.Collections.Generic.List[string]]::new()

    # Narrow fallback: keep the fixed 6-row geometry but render a single-line title + blank rows.
    if ($W -lt 50 -or $infoW -lt 1 -or $innerW -lt 4) {
        $title = if ($clock) { $wordmark + '   ' + $clock } else { $wordmark }
        $rows.Add((& $wrap 'header-title' (& $padPlain ('  ' + $title))))
        while ($rows.Count -lt 6) { $rows.Add((& $wrap 'header-meta' (& $padPlain ''))) }
        return $rows.ToArray()
    }

    # Row 0: titlebar
    if ($clock) {
        $mid = [Math]::Max(0, $W - $wordmark.Length - $clock.Length - 8)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' },
            @{ R = 'header-title'; T = $wordmark },
            @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ') },
            @{ R = 'header-meta'; T = $clock },
            @{ R = 'separator'; T = ' ─┐' }
        )))
    } else {
        $mid = [Math]::Max(0, $W - $wordmark.Length - 7)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' },
            @{ R = 'header-title'; T = $wordmark },
            @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ─┐') }
        )))
    }

    # Inner-box content
    $cells = $innerW - 2
    $center = { param([string]$s)
        if ($s.Length -ge $cells) { return $s.Substring(0, $cells) }
        $pad = $cells - $s.Length
        (' ' * [Math]::Floor($pad / 2)) + $s + (' ' * [Math]::Ceiling($pad / 2))
    }
    if ($LogoCols -gt 0) {
        $content3 = ' ' * $cells; $content4 = ' ' * $cells; $mascotRole = 'separator'
    } else {
        $content3 = & $center '[~_~]'; $content4 = & $center '/|_|\'; $mascotRole = 'header-title'
    }
    $boxTop = '┌' + ('─' * $cells) + '┐'
    $boxBot = '└' + ('─' * $cells) + '┘'

    # Info lines
    $streamTxt = if ($Header.StreamOn) { 'on' } else { 'off' }
    $jsonTxt = [string]$Header.JsonMode; if ([string]::IsNullOrEmpty($jsonTxt)) { $jsonTxt = '?' }
    $lineA = 'Model: ' + [string]$Header.Model + '   STREAM ' + $streamTxt + '   JSON ' + $jsonTxt + '   turns ' + [string]$Header.Turns
    $tok = ''; if ([int]$Header.Tokens -gt 0) { $tok = 'tokens ' + $Header.Tokens }
    $lastS = ''
    if ($null -ne $Header.LastTurnSeconds) { $lastS = 'last ' + ([Math]::Floor([double]$Header.LastTurnSeconds * 10 + 0.5) / 10) + 's' }
    $lineB = (@($tok, $lastS) | Where-Object { $_ }) -join '   '
    $battText = [string]$Header.BatteryText
    $fit = { param([string]$t) if ($t.Length -gt $infoW) { $t.Substring(0, $infoW) } else { $t.PadRight($infoW) } }

    # Row 1: inner-box top + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $boxTop }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 2: logo row 1 + info line A
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = '│' }, @{ R = $mascotRole; T = $content3 }, @{ R = 'separator'; T = '│' }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit $lineA) }, @{ R = 'separator'; T = '│' }
    )))
    # Row 3: logo row 2 + info line B (+ battery span)
    if ($battText -and (($lineB.Length + 3 + $battText.Length) -le $infoW)) {
        $sep = if ($lineB) { '   ' } else { '' }
        $used = ($lineB + $sep + $battText)
        $tail = ' ' * ($infoW - $used.Length)
        $battRole = [string]$Header.BatteryRole; if (-not $battRole) { $battRole = 'header-meta' }
        $infoSegs = @(
            @{ R = 'header-meta'; T = ($lineB + $sep) },
            @{ R = $battRole; T = $battText },
            @{ R = 'header-meta'; T = $tail }
        )
    } else {
        $infoSegs = @(@{ R = 'header-meta'; T = (& $fit $lineB) })
    }
    $rows.Add((& $render (@(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = '│' }, @{ R = $mascotRole; T = $content4 }, @{ R = 'separator'; T = '│' }, @{ R = 'separator'; T = ' ' }
    ) + $infoSegs + @(@{ R = 'separator'; T = '│' }))))
    # Row 4: inner-box bottom + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $boxBot }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 5: outer bottom border
    $rows.Add((& $render @(@{ R = 'separator'; T = ('└' + ('─' * ($W - 2)) + '┘') })))

    return $rows.ToArray()
}
```

- [ ] **Step 4: Run → PASS** (6 tests). Lint → 0 Errors. (If a width assertion fails, the segment widths must sum to W — recheck `infoW = W - innerW - 4` and the row segment lengths; do NOT change the tests.)

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAITuiHeaderPanel.ps1 tests/Private.HeaderPanel.Tests.ps1
git commit -m "feat: pure framed TUI header panel renderer

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 3: Geometry shift — wire the panel + move the viewport (frame, events, reducer)

**Files:**
- Modify: `Private/Get-GenAITuiFrame.ps1`, `Private/Convert-GenAITuiEvent.ps1`, `Private/Update-GenAITuiState.ps1`
- Test: `tests/Private.TuiFrame.Tests.ps1`, `tests/Private.TuiEvents.Tests.ps1`, `tests/Private.TuiState.Tests.ps1`, plus any other geometry-dependent TUI test the full suite flags (e.g. `tests/Private.TuiSelection.Tests.ps1`, `tests/Private.TuiStateShadow.Tests.ps1`).

**Interfaces:**
- Consumes: `Get-GenAITuiHeaderHeight` (Task 1), `Format-GenAITuiHeaderPanel` (Task 2).
- Produces: the header is now 6 rows (the panel); viewport content occupies screen rows `7..H-2` (`viewH = H - 8`); mouse `viewTop = 7`. Status row = `H-1`, input row = `H` (unchanged). Total frame rows still exactly `Height`.

**Geometry rules (apply consistently in code AND tests):** with header height `hh = 6`:
- Frame rows (0-based indices): header = `0..5`; viewport = `6..(Height-3)` (count = `Height-8`); status = `Height-2`; input = `Height-1`.
- Reducer/frame `viewH = max(8, Height) - 6 - 2`.
- Event mouse: first viewport screen row is `7` (1-based) ⇒ `MouseY = 6`; `viewTop = 7`.
- For meaningful viewport tests, use `Height = 14` (⇒ `viewH = 6`, viewport indices `6..11`, status `12`, input `13`).

- [ ] **Step 1: Edit `Get-GenAITuiFrame.ps1` — header build + viewH.**

(a) Change the viewport-height line near the top:
```powershell
    $viewH = $H - 5
```
to:
```powershell
    $viewH = $H - (Get-GenAITuiHeaderHeight) - 2
```
(b) Replace the ENTIRE header section — from the `# --- Header (rows 1-3) ---` comment through the line that adds the separator rule (`$rows.Add((& $colorRow (& $padHdr ('  ' + ('-' * ...))) 'separator'))`), i.e. the `$hdr`/`$logoCols`/`$padHdr`/`$h1`/`$h2meta`/battery-branch/separator block — with:
```powershell
    # --- Header (rows 1..6): framed panel (bordered logo + titlebar clock + info) ---
    $hdr = $State.Header
    $logoCols = 0
    if ($hdr.LogoCols) { $logoCols = [Math]::Max(0, [Math]::Min([int]$hdr.LogoCols, $W - 20)) }
    foreach ($r in (Format-GenAITuiHeaderPanel -Header $hdr -Width $W -ColorMap $colorMap -LogoCols $logoCols)) {
        $rows.Add($r)
    }
```
(This removes the old `$padHdr` lambda and the h1/h2/separator inline code. The viewport loop, status row, input row, and autocomplete overlay below are UNCHANGED — they are positional / `H`-relative.)

- [ ] **Step 2: Edit `Convert-GenAITuiEvent.ps1` — mouse viewTop.** In the `'Mouse'` branch, change:
```powershell
            $viewTop = 4; $viewBottom = $H - 2
```
to:
```powershell
            $viewTop = (Get-GenAITuiHeaderHeight) + 1; $viewBottom = $H - 2
```

- [ ] **Step 3: Edit `Update-GenAITuiState.ps1` — viewH (two sites).** Change the top-of-function line:
```powershell
    $viewH = [Math]::Max(8, [int]$State.Height) - 5
```
to:
```powershell
    $viewH = [Math]::Max(8, [int]$State.Height) - (Get-GenAITuiHeaderHeight) - 2
```
and the identical recompute inside the `'Resize'` case (`$viewH = [Math]::Max(8, [int]$State.Height) - 5`) the same way.

- [ ] **Step 4: Update the geometry-dependent tests.** Run the three test files; they will fail on the old row indices / header content. Update them to the geometry rules above:

  - **`tests/Private.TuiFrame.Tests.ps1`:**
    - Header-content assertions: the wordmark is now on `Rows[0]` (titlebar); `Model:`/`STREAM`/`turns`/battery are now on inner rows (`Rows[2]`/`Rows[3]`), NOT `Rows[1]`. The old dashed-`separator` rule assertion is gone (replaced by the bottom border `Rows[5]`). Re-point each header assertion to the panel layout (use the `Format-GenAITuiHeaderPanel` behavior from Task 2). Example — the existing "shows the wordmark and model in the header" test:
      ```powershell
      $f.Rows[0] | Should -Match 'PowerGenAI v2\.0\.0'   # titlebar
      ($f.Rows[0..5] -join "`n") | Should -Match 'test-model'  # model is somewhere in the panel
      ```
    - Viewport assertions: bump `Width=40; Height=10` states to `Height=14` where a viewport is exercised, and change viewport row indices from `Rows[3..7]` to `Rows[6..11]`, status from `Rows[8]` to `Rows[12]`, input from `Rows[9]` to `Rows[13]`. Example — "renders the live tail and LIVE status":
      ```powershell
      $script:st.Height = 14
      ...
      ($f.Rows[6..11] -join '') | Should -Match 'line20'
      $f.Rows[12] | Should -Match 'LIVE'
      ```
    - The "returns exactly Height rows, each padded to Width" test stays valid (still `Height` rows of `Width`); keep it.
    - Battery span test: assert the battery appears in the panel rows (`Rows[0..5]`) in its level color (it now lives on the inner info line, `Rows[3]`).
    - Sidebar Describe: the sidebar is in the VIEWPORT band — its rows now start at index 6. Update its row-range assertions (e.g. `Rows[3..9]` → `Rows[6..(Height-3)]` with `Height` large enough).
    - The "reserves LogoCols in the header rows" test: re-express against the panel (the inner box occupies the logo columns within `Rows[1..4]`); update or replace with an assertion that the panel reserves the inner box.
  - **`tests/Private.TuiEvents.Tests.ps1`:** the mouse tests use `Height=20`. With `viewTop=7`: "starts selection only inside the viewport" — a click at the first viewport row is `MouseY=6` (was `MouseY=3`); update those `MouseY` values and the expected `Row` (still `0` at the top of the viewport). The out-of-viewport cases become `MouseY<6` (header) → `None` and `MouseY>H-2` → `None`.
  - **`tests/Private.TuiState.Tests.ps1`:** scroll/window tests that depend on `viewH` — recompute expected offsets with `viewH = Height-8` (use a larger `Height` if needed so the viewport is non-trivial).
  - **Any other failing TUI test** (run the full suite): apply the same rules. Common culprits: `Private.TuiSelection.Tests.ps1`, `Private.TuiStateShadow.Tests.ps1` (they simulate frame+state geometry).

- [ ] **Step 5: Verify.**
Run each edited test file, then the full suite:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed (report the count).
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Lint the three impl files → 0 Errors.

- [ ] **Step 6: Commit**

```bash
git add Private/Get-GenAITuiFrame.ps1 Private/Convert-GenAITuiEvent.ps1 Private/Update-GenAITuiState.ps1 tests/Private.TuiFrame.Tests.ps1 tests/Private.TuiEvents.Tests.ps1 tests/Private.TuiState.Tests.ps1
# include any other test files you had to update:
git add -A
git commit -m "feat: 6-row framed header panel + shifted viewport geometry

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 4: Sixel rescale + reposition

**Files:**
- Modify: `Private/Get-GenAITuiLogo.ps1`, `Private/Show-GenAITuiLogo.ps1`

**Interfaces:**
- Consumes: `ConvertTo-GenAISixel` (existing; `-Scale` multiplier).
- Produces: `Get-GenAITuiLogo -> @{ Sixel; Cols }` rescaled to a ~2-row logo (Scale 3) with `Cols` recomputed; `Show-GenAITuiLogo` writes the sixel inside the inner box (row 3, the cell just inside the inner-box left border) instead of `1;1H`.

This is thin console glue (CI-untested). Verify by module load + the full suite staying green (the pure frame already reserves `LogoCols` via `Header.LogoCols`).

- [ ] **Step 1: Rescale the logo.** In `Private/Get-GenAITuiLogo.ps1`, change the encode + `Cols`:
```powershell
    if (-not $script:genAITuiLogoSixel) {
        $script:genAITuiLogoSixel = ConvertTo-GenAISixel -Bitmap $script:GenAITuiLogoBitmap -Palette $script:GenAITuiLogoPalette -Scale 4
    }
    return @{ Sixel = $script:genAITuiLogoSixel; Cols = 13 }
```
to:
```powershell
    if (-not $script:genAITuiLogoSixel) {
        # Scale 3 (72x42 px) fits the panel's 2-row inner logo box (down from the old 3-row Scale 4).
        $script:genAITuiLogoSixel = ConvertTo-GenAISixel -Bitmap $script:GenAITuiLogoBitmap -Palette $script:GenAITuiLogoPalette -Scale 3
    }
    return @{ Sixel = $script:genAITuiLogoSixel; Cols = 11 }
```
(`Cols = 11` = the inner-box width reserved: ~72 px / ~8 px cells ≈ 9 content cells + 2 box borders. The pure panel draws the inner box at this width and the info reflows to its right; the exact cell count can be nudged if the box and pixels visibly misalign on a real terminal — keep the drawn box width `LogoCols` and the sixel position in sync.)

- [ ] **Step 2: Reposition the sixel inside the inner box.** In `Private/Show-GenAITuiLogo.ps1`, change the cursor address:
```powershell
        try { [Console]::Write([char]27 + '[1;1H' + $logo.Sixel) } catch { Write-Verbose 'sixel emit failed' }
```
to:
```powershell
        # The inner logo box lives at panel row 2 (top border), so the logo content begins at screen
        # row 3, column 4 (outer '│' col1, gutter col2, inner '│' col3, first content cell col4).
        try { [Console]::Write([char]27 + '[3;4H' + $logo.Sixel) } catch { Write-Verbose 'sixel emit failed' }
```

- [ ] **Step 3: Verify.**
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed.
Lint both files → 0 Errors.
(If any frame test hardcoded `LogoCols=13`, update it to the new reservation or assert behavior generically; report it.)

- [ ] **Step 4: Commit**

```bash
git add Private/Get-GenAITuiLogo.ps1 Private/Show-GenAITuiLogo.ps1
git commit -m "feat: rescale + reposition the Sixel logo for the framed header box

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 5: Live HH:mm clock

**Files:**
- Modify: `Private/Update-GenAITuiHeader.ps1`, `Private/Invoke-GenAITuiLoop.ps1`
- Test: `tests/Private.TuiHeader.Tests.ps1` (append a clock assertion)

**Interfaces:**
- Consumes: nothing new.
- Produces: `Update-GenAITuiHeader` sets `$State.Header.Clock = (Get-Date).ToString('HH:mm')`; the loop inits `Header.Clock=''` and, on idle ticks, forces a header repaint when the minute rolls over (`$script:genAITuiClockMinute`).

- [ ] **Step 1: Append the clock test** to `tests/Private.TuiHeader.Tests.ps1` (inside the existing `Describe 'Update-GenAITuiHeader'`, with the existing `Mock Get-GenAIBatteryStatus { @{ Present=$false; Percent=0; Charging=$false } }` pattern so the probe stays inert):

```powershell
    It 'sets the header clock to HH:mm' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Present = $false; Percent = 0; Charging = $false } }
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $st = @{ Header = @{ Version=''; Model=''; Turns=0; Tokens=0; StreamOn=$false; JsonMode='?'; LastTurnSeconds=$null; BatteryText=''; BatteryRole=''; Clock='' } }
            Update-GenAITuiHeader -State $st
            $st.Header.Clock | Should -Match '^\d{2}:\d{2}$'
        }
    }
```

- [ ] **Step 2: Run → FAIL** (Clock not set).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiHeader.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Set the clock in `Update-GenAITuiHeader`.** At the END of the function body (after the battery block, before the closing brace), add:
```powershell
    $State.Header.Clock = (Get-Date).ToString('HH:mm')
```

- [ ] **Step 4: Init + idle-tick in `Invoke-GenAITuiLoop`.**
(a) In the `$state` literal's `Header = @{ ... }`, add `Clock = ''` (alongside `BatteryText=''; BatteryRole=''`):
```powershell
        Header = @{ Version = '2.0.0'; Model = $Model; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = ''; Clock = '' }
```
(b) In the idle branch (where `Read-GenAITuiEvent` returns `$null`, near the drag auto-scroll handling), add a minute-rollover repaint at the TOP of the `if ($null -eq $ev) { ... }` block:
```powershell
            if ($null -eq $ev) {
                $nowMin = (Get-Date).ToString('HH:mm')
                if ($nowMin -ne $script:genAITuiClockMinute) {
                    $script:genAITuiClockMinute = $nowMin
                    $dirty = $true
                }
                # (existing drag auto-scroll handling follows)
```
(Read the file to place this correctly — keep the existing drag-auto-scroll logic that follows; this just adds a once-per-minute dirty flag so the header clock ticks while idle. `$script:genAITuiClockMinute` starts `$null`, so the first idle tick paints it.)

- [ ] **Step 5: Verify.**
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiHeader.Tests.ps1 -Output Detailed"` → PASS.
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Full suite → 0 failed (report count). Lint both impl files → 0 Errors.

- [ ] **Step 6: Commit**

```bash
git add Private/Update-GenAITuiHeader.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Private.TuiHeader.Tests.ps1
git commit -m "feat: live HH:mm clock in the header titlebar (minute-rollover repaint)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

## Self-Review

**1. Spec coverage:**
- Header-height constant centralization → Task 1. ✅
- Framed panel (outer border, inner logo box, titlebar wordmark+clock, info reflow, battery span, no-sixel ASCII fallback, narrow single-line fallback) → Task 2. ✅
- 6-row geometry threaded through frame/event/reducer → Task 3 (+ test churn called out). ✅
- Sixel rescale (2 rows) + reposition inside the box → Task 4. ✅
- Live HH:mm clock set in Update-GenAITuiHeader + minute-rollover idle repaint + loop init → Task 5. ✅
- Reuse existing roles (separator/header-title/header-meta + battery role); no new theme colors → Task 2. ✅
- Scope = TUI header only (static banner untouched) → no task touches Show-GenAIBanner. ✅
- Deploy boundary (Private + loop; local only) → respected. ✅

**2. Placeholder scan:** No TBD/vague code steps. Task 3's test-update step is mechanical and bounded by explicit geometry rules + concrete before/after examples (a refactor's test churn, not a placeholder). ✅

**3. Type consistency:** `Get-GenAITuiHeaderHeight -> [int]` (Task 1) consumed by frame/event/reducer (Task 3). `Format-GenAITuiHeaderPanel -Header -Width -ColorMap -LogoCols -> string[]` (Task 2) called by the frame with exactly those args (Task 3). `Header.Clock` set in Task 5, read by the panel (Task 2) — consistent key name. `Header.BatteryText`/`BatteryRole`/`LogoCols` keys match their producers. The viewport geometry (`viewH = H-8`, `viewTop = 7`) is identical across frame, event, and reducer because all derive from `Get-GenAITuiHeaderHeight`. ✅

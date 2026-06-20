# Header Panel Polish Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the inner box around the Sixel, restore the larger Sixel, and replace the entry shimmer animation with a static theme-driven wordmark gradient.

**Architecture:** Get-GenAIGradientText becomes static-by-default with `-From`/`-To` endpoints; two `gradient-*` roles are added to the default theme; the panel renders the logo region without a box and gradient-colors the wordmark from endpoints the frame/loop supply (TrueColor only); the loop drops the animation and the logo reverts to Scale 4.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Pure helpers stay pure (no I/O). The panel/gradient are pure; the loop + Sixel are CI-untested glue.
- **Header height unchanged (6 rows).** No change to `Get-GenAITuiHeaderHeight` or the viewport/event/reducer geometry.
- **Default theme stays visually identical** (minus the animation): default gradient endpoints = cyan `@(59,194,212)` / magenta `@(212,59,180)`.
- **Gradient is TrueColor-only:** non-TrueColor hosts render a solid `header-title` wordmark (no 24-bit codes leaked).
- **Reuse the existing role/theme model.** `gradient-from`/`gradient-to` are new roles on the `default` theme; `Resolve-GenAITheme` already backfills missing roles from default.
- **Box-drawing chars** (`┌ ─ ┐ │ └ ┘`) and the `[~_~]` mascot are literal — write files UTF-8. Each header row stays exactly `Width` visible chars.
- **Scope: TUI header only.** Don't touch the static startup banner.
- **Lint:** `Invoke-ScriptAnalyzer -Path ./<file> -Settings ./PSScriptAnalyzerSettings.psd1` → 0 Errors.
- **One commit per task**, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
  `git add` impl + test files; verify `git show --stat HEAD`.
- Run one test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`

## File Structure

- `Private/Get-GenAIGradientText.ps1` (modify) — `-From`/`-To` params + static default.
- `Private/Get-GenAIThemeRegistry.ps1` (modify) — `gradient-from`/`gradient-to` on `default`.
- `Private/Format-GenAITuiHeaderPanel.ps1` (modify) — drop inner box; gradient wordmark via `-GradientFrom`/`-GradientTo`.
- `Private/Get-GenAITuiLogo.ps1` + `Private/Show-GenAITuiLogo.ps1` (modify) — restore Scale 4 / Cols 13 + reposition.
- `Private/Get-GenAITuiFrame.ps1` (modify) — pass `$State.GradientFrom`/`$State.GradientTo` to the panel.
- `Private/Invoke-GenAITuiLoop.ps1` (modify) — set `$State.GradientFrom`/`To` from the theme (TrueColor only); delete the shimmer block.
- Tests: `tests/Private.GradientText.Tests.ps1` (new); updates to `tests/Private.Theme*.Tests.ps1` (or a new theme-gradient test), `tests/Private.HeaderPanel.Tests.ps1`, `tests/Private.Sixel.Tests.ps1`, `tests/Private.TuiFrame.Tests.ps1`.

---

### Task 1: `Get-GenAIGradientText` — `-From`/`-To` + static default

**Files:**
- Modify: `Private/Get-GenAIGradientText.ps1`
- Test: `tests/Private.GradientText.Tests.ps1` (new)

**Interfaces:**
- Produces: `Get-GenAIGradientText -Text <string> [-From <int[]>] [-To <int[]>] [-Phase <double>] -> string`. Per-char `ESC[38;2;r;g;bm` ramp from `-From` (default `@(59,194,212)`) to `-To` (default `@(212,59,180)`). **Static by default** (`-Phase = -1`): the white highlight only appears when `-Phase` is in `[0,1]`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.GradientText.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIGradientText' {
    It 'ramps from -From to -To with no highlight by default (static)' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $g = Get-GenAIGradientText -Text 'AB' -From @(10,20,30) -To @(40,50,60)
            $g | Should -Match ([regex]::Escape("$e[38;2;10;20;30m") + 'A')
            $g | Should -Match ([regex]::Escape("$e[38;2;40;50;60m") + 'B')
        }
    }
    It 'defaults to the cyan->magenta endpoints' {
        InModuleScope PowerGenAI {
            $e = [char]27
            (Get-GenAIGradientText -Text 'X') | Should -Match ([regex]::Escape("$e[38;2;59;194;212m") + 'X')
        }
    }
    It 'still injects a white highlight when -Phase is given (back-compat)' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $g = Get-GenAIGradientText -Text '12345' -From @(0,0,0) -To @(0,0,0) -Phase 0.5
            $g | Should -Match ([regex]::Escape("$e[38;2;255;255;255m"))
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** (`-From` not a parameter yet; default has a highlight).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GradientText.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Implement** — replace the `param(...)` block and the two hardcoded color lines:

Change the param block from:
```powershell
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [double]$Phase = 0
    )
```
to:
```powershell
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [int[]]$From = @(59, 194, 212),
        [int[]]$To = @(212, 59, 180),
        [double]$Phase = -1
    )
```
And delete the now-redundant hardcoded endpoint lines:
```powershell
    $from = @(59, 194, 212)
    $to = @(212, 59, 180)
```
(The body already references `$from`/`$to`; rename those references to the new `$From`/`$To` params — PowerShell variables are case-insensitive, so `$from`/`$to` in the loop already resolve to the new `$From`/`$To`. Just remove the two assignment lines.) Also update the `.DESCRIPTION` to note `-From`/`-To` and that the highlight is opt-in via `-Phase >= 0`.

- [ ] **Step 4: Run → PASS** (3 tests). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAIGradientText.ps1 tests/Private.GradientText.Tests.ps1
git commit -m "feat: gradient text takes -From/-To and is static by default

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 2: Theme gradient roles

**Files:**
- Modify: `Private/Get-GenAIThemeRegistry.ps1`
- Test: `tests/Private.ThemeGradient.Tests.ps1` (new)

**Interfaces:**
- Produces: the `default` theme's `Roles` includes `gradient-from = @(59,194,212)` and `gradient-to = @(212,59,180)`. Via `Resolve-GenAITheme`, every theme inherits these unless it defines its own.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ThemeGradient.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Theme gradient roles' {
    It 'default theme defines gradient-from/gradient-to' {
        InModuleScope PowerGenAI {
            $d = (Get-GenAIThemeRegistry)['default']
            ($d.Roles['gradient-from'] -join ',') | Should -Be '59,194,212'
            ($d.Roles['gradient-to'] -join ',')   | Should -Be '212,59,180'
        }
    }
    It 'a theme without its own pair inherits the default gradient' {
        InModuleScope PowerGenAI {
            $t = Resolve-GenAITheme -Name 'mono'
            ($t.Roles['gradient-from'] -join ',') | Should -Be '59,194,212'
            ($t.Roles['gradient-to'] -join ',')   | Should -Be '212,59,180'
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** (roles absent).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ThemeGradient.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Implement** — in `Get-GenAIThemeRegistry.ps1`, add the two roles to the `$default.Roles` hashtable (e.g. after the `'notice-dim' = @(128,128,128)` line, inside the same `Roles = @{ ... }`):
```powershell
            'gradient-from' = @(59,194,212); 'gradient-to' = @(212,59,180)
```
(Only the `default` theme needs them; `Resolve-GenAITheme` backfills the rest.)

- [ ] **Step 4: Run → PASS.** Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAIThemeRegistry.ps1 tests/Private.ThemeGradient.Tests.ps1
git commit -m "feat: default theme gradient-from/gradient-to roles

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 3: Panel — remove inner box + gradient wordmark

**Files:**
- Modify: `Private/Format-GenAITuiHeaderPanel.ps1`
- Test: `tests/Private.HeaderPanel.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGradientText -From -To` (Task 1).
- Produces: `Format-GenAITuiHeaderPanel -Header -Width [-ColorMap] [-LogoCols] [-GradientFrom <int[]>] [-GradientTo <int[]>] -> string[]`. The logo region is `LogoCols` blank columns (no box; Sixel overlays) or the centered `[~_~]`/`/|_|\` ASCII mascot when `LogoCols=0`. When both gradient endpoints are supplied, the titlebar wordmark is per-char gradient-colored; otherwise solid `header-title`. Still exactly 6 rows × `Width`.

- [ ] **Step 1: Update the tests.** In `tests/Private.HeaderPanel.Tests.ps1`:
  - REPLACE the `'draws the inner logo box and the info beside it'` test with a no-inner-box + info test:
  ```powershell
    It 'has no inner box around the logo, just the outer frame, with info beside it' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $e = [char]27
            $joined = ($rows | ForEach-Object { $_ -replace "$e\[[0-9;]*m", '' }) -join "`n"
            ([regex]::Matches($joined, [char]0x250C)).Count | Should -Be 1   # exactly one top-left corner (outer)
            ([regex]::Matches($joined, [char]0x2514)).Count | Should -Be 1   # exactly one bottom-left corner (outer)
            $joined | Should -Match 'Model: opus-4-8'
            $joined | Should -Match 'turns 3'
        }
    }
  ```
  - ADD a gradient test:
  ```powershell
    It 'gradient-colors the wordmark when endpoints are supplied' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10 -GradientFrom @(255,0,0) -GradientTo @(0,0,255))
            $rows[0] | Should -Match ([regex]::Escape("$e[38;2;255;0;0m"))   # first wordmark char = From
        }
    }
    It 'renders a solid wordmark when no gradient endpoints are supplied' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $rows[0] | Should -Match ([regex]::Escape("$e[96m") + 'PowerGenAI')   # header-title (96 in $cm)
        }
    }
  ```
  - The existing ASCII-mascot test (`LogoCols 0` → `[~_~]`) and the width/titlebar/narrow tests stay (they still hold).

- [ ] **Step 2: Run → FAIL** (inner box still drawn; gradient not applied).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HeaderPanel.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Replace the whole function body** with this (drops the inner box, adds the gradient wordmark; the `$render` helper now passes through a `Raw` segment for the pre-colored gradient):

```powershell
# Private/Format-GenAITuiHeaderPanel.ps1
function Format-GenAITuiHeaderPanel {
    <#
    .SYNOPSIS
        Renders the 6-row framed TUI header panel (floating logo + titlebar clock + info).
    .DESCRIPTION
        Pure. Returns exactly 6 ANSI rows, each exactly -Width visible chars. Row 0 is the titlebar
        (outer top border, wordmark left, Header.Clock right); rows 1-4 are the outer sides with the
        logo floating in the left LogoCols columns (the Sixel overlays them; no inner box) and the
        model/stream/JSON/turns/tokens/battery info reflowed onto the two middle rows beside it; row 5
        is the bottom border. Borders use 'separator', the wordmark/mascot 'header-title', info/clock
        'header-meta', the battery span its own level role. When LogoCols is 0 (no Sixel) the logo
        columns hold the centered [~_~]/'/|_|\' ASCII mascot. When -GradientFrom and -GradientTo are
        both supplied, the wordmark is rendered per-char via Get-GenAIGradientText (static); otherwise
        it is solid 'header-title'. Width too small -> single-line title padded to 6 rows.
    .PARAMETER Header
        TUI header state (Version, Model, StreamOn, JsonMode, Turns, Tokens, LastTurnSeconds,
        BatteryText, BatteryRole, Clock).
    .PARAMETER Width
        Total header width in visible columns.
    .PARAMETER ColorMap
        Role -> SGR code map.
    .PARAMETER LogoCols
        Columns reserved for the logo (Sixel overlay). 0 => ASCII mascot fallback.
    .PARAMETER GradientFrom
        Optional RGB start for the wordmark gradient (TrueColor only). Omit for a solid wordmark.
    .PARAMETER GradientTo
        Optional RGB end for the wordmark gradient.
    .EXAMPLE
        Format-GenAITuiHeaderPanel -Header $h -Width 80 -ColorMap $m -LogoCols 13 -GradientFrom @(59,194,212) -GradientTo @(212,59,180)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Header,
        [Parameter(Mandatory = $true)][int]$Width,
        [hashtable]$ColorMap = @{},
        [int]$LogoCols = 0,
        [int[]]$GradientFrom = $null,
        [int[]]$GradientTo = $null
    )

    $e = [char]27
    $W = [Math]::Max(8, $Width)
    $wrap = { param([string]$role, [string]$t)
        $c = $ColorMap[$role]; if (-not $c) { $c = 37 }
        "$e[" + $c + 'm' + $t + "$e[0m"
    }
    $render = { param($segs) ($segs | ForEach-Object { if ($null -ne $_.Raw) { [string]$_.Raw } else { & $wrap $_.R $_.T } }) -join '' }
    $padPlain = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }

    $ver = [string]$Header.Version
    $wordmark = 'PowerGenAI v' + $ver
    $clock = [string]$Header.Clock
    $innerW = if ($LogoCols -gt 0) { $LogoCols } else { 9 }
    $infoW = $W - $innerW - 4

    $rows = [System.Collections.Generic.List[string]]::new()

    if ($W -lt 50 -or $infoW -lt 1 -or $innerW -lt 4) {
        $title = if ($clock) { $wordmark + '   ' + $clock } else { $wordmark }
        $rows.Add((& $wrap 'header-title' (& $padPlain ('  ' + $title))))
        while ($rows.Count -lt 6) { $rows.Add((& $wrap 'header-meta' (& $padPlain ''))) }
        return $rows.ToArray()
    }

    # Wordmark: gradient when both endpoints supplied, else solid header-title.
    $wordmarkSeg = if ($GradientFrom -and $GradientTo) {
        @{ Raw = (Get-GenAIGradientText -Text $wordmark -From $GradientFrom -To $GradientTo) }
    } else {
        @{ R = 'header-title'; T = $wordmark }
    }

    # Row 0: titlebar
    if ($clock) {
        $mid = [Math]::Max(0, $W - $wordmark.Length - $clock.Length - 8)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' }, $wordmarkSeg,
            @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ') }, @{ R = 'header-meta'; T = $clock }, @{ R = 'separator'; T = ' ─┐' }
        )))
    } else {
        $mid = [Math]::Max(0, $W - $wordmark.Length - 7)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' }, $wordmarkSeg, @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ─┐') }
        )))
    }

    # Logo region (no inner box): innerW blank cells the Sixel overlays, or the centered ASCII mascot.
    $center = { param([string]$s)
        if ($s.Length -ge $innerW) { return $s.Substring(0, $innerW) }
        $pad = $innerW - $s.Length
        (' ' * [Math]::Floor($pad / 2)) + $s + (' ' * [Math]::Ceiling($pad / 2))
    }
    $logoBlank = ' ' * $innerW
    if ($LogoCols -gt 0) {
        $logo1 = $logoBlank; $logo2 = $logoBlank; $mascotRole = 'separator'
    } else {
        $logo1 = & $center '[~_~]'; $logo2 = & $center '/|_|\'; $mascotRole = 'header-title'
    }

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

    # Row 1: blank logo + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $logoBlank }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 2: logo line 1 + info line A
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = $mascotRole; T = $logo1 }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit $lineA) }, @{ R = 'separator'; T = '│' }
    )))
    # Row 3: logo line 2 + info line B (+ battery span)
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
        @{ R = 'separator'; T = '│ ' }, @{ R = $mascotRole; T = $logo2 }, @{ R = 'separator'; T = ' ' }
    ) + $infoSegs + @(@{ R = 'separator'; T = '│' }))))
    # Row 4: blank logo + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $logoBlank }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 5: outer bottom border
    $rows.Add((& $render @(@{ R = 'separator'; T = ('└' + ('─' * ($W - 2)) + '┘') })))

    return $rows.ToArray()
}
```

- [ ] **Step 4: Run → PASS** (updated + existing HeaderPanel tests). Lint → 0 Errors. (Width invariant: rows 1-4 = `2 + innerW + 1 + infoW + 1 = W` with `infoW = W-innerW-4`.)

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAITuiHeaderPanel.ps1 tests/Private.HeaderPanel.Tests.ps1
git commit -m "feat: drop the inner logo box; gradient-color the header wordmark

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 4: Restore the larger Sixel

**Files:**
- Modify: `Private/Get-GenAITuiLogo.ps1`, `Private/Show-GenAITuiLogo.ps1`
- Test: `tests/Private.Sixel.Tests.ps1`, `tests/Private.TuiFrame.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAITuiLogo -> @{ Sixel; Cols=13 }` at Scale 4 (96×56 px). `Show-GenAITuiLogo` writes the logo at the box-less content origin (screen row 2, col 3).

- [ ] **Step 1: Update the Sixel test.** In `tests/Private.Sixel.Tests.ps1`, the logo test currently expects the Scale-3 raster (`72;42`) and `Cols 11`. Change those expectations back to Scale 4: the raster attribute `"1;1;96;56"` (24×4 = 96 wide, 14×4 = 56 tall) and `Cols` 13. (Find the assertions referencing `72`, `42`, or `Cols ... 11` and set them to `96`, `56`, `13`.)

- [ ] **Step 2: Update the frame LogoCols test.** In `tests/Private.TuiFrame.Tests.ps1`, the test that passes a `LogoCols` input of `11` (changed during the panel feature) → set it back to `13`. (Search the file for `LogoCols` / `11`.)

- [ ] **Step 3: Run → FAIL** (logo still Scale 3 / Cols 11).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Sixel.Tests.ps1 -Output Detailed"`

- [ ] **Step 4: Restore the scale + Cols.** In `Private/Get-GenAITuiLogo.ps1`, change:
```powershell
    if (-not $script:genAITuiLogoSixel) {
        # Scale 3 (72x42 px) fits the panel's 2-row inner logo box (down from the old 3-row Scale 4).
        $script:genAITuiLogoSixel = ConvertTo-GenAISixel -Bitmap $script:GenAITuiLogoBitmap -Palette $script:GenAITuiLogoPalette -Scale 3
    }
    return @{ Sixel = $script:genAITuiLogoSixel; Cols = 11 }
```
to:
```powershell
    if (-not $script:genAITuiLogoSixel) {
        # Scale 4 (96x56 px, ~3 text rows) - the full-size logo, now that the inner box is gone.
        $script:genAITuiLogoSixel = ConvertTo-GenAISixel -Bitmap $script:GenAITuiLogoBitmap -Palette $script:GenAITuiLogoPalette -Scale 4
    }
    return @{ Sixel = $script:genAITuiLogoSixel; Cols = 13 }
```
(Update the function's CBH if it mentions Scale 3 / Cols 11.)

- [ ] **Step 5: Reposition the Sixel.** In `Private/Show-GenAITuiLogo.ps1`, change the cursor address:
```powershell
        try { [Console]::Write([char]27 + '[3;4H' + $logo.Sixel) } catch { Write-Verbose 'sixel emit failed' }
```
to:
```powershell
        # No inner box now: the logo floats in the content area. Top-left of content = screen row 2,
        # column 3 (outer 'pipe' col1, gutter col2, first content cell col3). The ~3-row logo spans rows 2-4.
        try { [Console]::Write([char]27 + '[2;3H' + $logo.Sixel) } catch { Write-Verbose 'sixel emit failed' }
```
(Use a pure-ASCII comment so the file stays BOM-less/lint-clean.)

- [ ] **Step 6: Verify.**
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed (report count).
Lint both impl files → 0 Errors.

- [ ] **Step 7: Commit**

```bash
git add Private/Get-GenAITuiLogo.ps1 Private/Show-GenAITuiLogo.ps1 tests/Private.Sixel.Tests.ps1 tests/Private.TuiFrame.Tests.ps1
git commit -m "feat: restore the full-size Sixel logo (Scale 4) in the box-less panel

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 5: Wire the gradient through frame + loop; delete the animation

**Files:**
- Modify: `Private/Get-GenAITuiFrame.ps1`, `Private/Invoke-GenAITuiLoop.ps1`

**Interfaces:**
- Consumes: `Format-GenAITuiHeaderPanel -GradientFrom -GradientTo` (Task 3), the `gradient-from`/`gradient-to` theme roles (Task 2).
- Produces: the frame forwards `$State.GradientFrom`/`$State.GradientTo` to the panel; the loop sets them from the active theme **only on TrueColor** and no longer runs the entry shimmer.

This is CI-untested glue; verified by module load + full suite (+ your re-eyeball). The pure panel gradient is already covered by Task 3.

- [ ] **Step 1: Frame passes the endpoints.** In `Private/Get-GenAITuiFrame.ps1`, the header section calls:
```powershell
    foreach ($r in (Format-GenAITuiHeaderPanel -Header $hdr -Width $W -ColorMap $colorMap -LogoCols $logoCols)) {
        $rows.Add($r)
    }
```
Change the call to forward the gradient endpoints from state (absent → `$null` → solid wordmark):
```powershell
    foreach ($r in (Format-GenAITuiHeaderPanel -Header $hdr -Width $W -ColorMap $colorMap -LogoCols $logoCols -GradientFrom $State.GradientFrom -GradientTo $State.GradientTo)) {
        $rows.Add($r)
    }
```

- [ ] **Step 2: Loop sets the endpoints (TrueColor only) + delete the animation.** In `Private/Invoke-GenAITuiLoop.ps1`:

(a) After the `$state` hashtable is created and `$caps = Get-GenAITerminalCapability` is available (the ColorMap is already built from the active theme), set the gradient endpoints on the state when TrueColor:
```powershell
    if ($caps.TrueColor) {
        $gradTheme = if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }
        $state.GradientFrom = $gradTheme.Roles['gradient-from']
        $state.GradientTo = $gradTheme.Roles['gradient-to']
    }
```
(Place this near where `$caps` / `$state.Header.LogoCols` are set, before the main render. `$state` has no GradientFrom/To key otherwise, which is fine — the frame passes `$null` and the panel renders a solid wordmark.)

(b) DELETE the entry-shimmer block — the whole:
```powershell
        if ($caps.TrueColor -and $caps.Anim) {
            # Full-frame entry shimmer: ...
            ... (the for ($p = 0; $p -le 14; ...) loop) ...
            $script:genAITuiPrevRows = @()
        } else {
            $dirty = $false
        }
```
and replace it with just:
```powershell
        $dirty = $false
```
(The initial frame was already rendered by the `Invoke-GenAITuiRender ... (Get-GenAITuiFrame ...)` + `& $emitLogo` lines just above; it now carries the static gradient wordmark. `Get-GenAIGradientText` is no longer called here.)

- [ ] **Step 3: Verify.**
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed (report count).
Lint both impl files → 0 Errors.
Optional sanity: confirm `Get-GenAIGradientText` has no remaining caller other than the panel (`grep` the source) — the shimmer was the only other one.

- [ ] **Step 4: Commit**

```bash
git add Private/Get-GenAITuiFrame.ps1 Private/Invoke-GenAITuiLoop.ps1
git commit -m "feat: wire theme gradient to the wordmark; remove the entry animation

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

## Self-Review

**1. Spec coverage:**
- Inner box removed, 6 rows kept, logo floats → Task 3. ✅
- Larger Sixel restored (Scale 4 / Cols 13 / repositioned) → Task 4. ✅
- `Get-GenAIGradientText` static + `-From`/`-To` → Task 1. ✅
- `gradient-from`/`gradient-to` theme roles (default cyan→magenta, inherited) → Task 2. ✅
- Wordmark gradient from theme endpoints, TrueColor-only, solid fallback → Tasks 3 (render) + 5 (wire/gate). ✅
- Entry shimmer deleted → Task 5. ✅
- Scope = TUI header only; no geometry change → respected. ✅

**2. Placeholder scan:** No TBD/vague steps; complete code for the new/changed pure pieces; the test-edit steps name the exact assertions to change. ✅

**3. Type consistency:** `Get-GenAIGradientText -Text -From -To -Phase` (Task 1) is called by the panel with `-Text -From -To` (Task 3). `Format-GenAITuiHeaderPanel`'s new `-GradientFrom`/`-GradientTo` (int[]) (Task 3) are passed by the frame from `$State.GradientFrom`/`$State.GradientTo` (Task 5), which the loop sets from `$theme.Roles['gradient-from']`/`['gradient-to']` (Task 5) — the same RGB int[] added to the default theme (Task 2). `Get-GenAITuiLogo` returns `Cols=13` (Task 4) → `Header.LogoCols` → panel `LogoCols`. Names/types consistent across tasks. ✅

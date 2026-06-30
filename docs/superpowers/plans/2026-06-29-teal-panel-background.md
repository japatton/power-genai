# Deep-Teal Panel Background — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Render a deep muted teal background behind the TUI header panel and the session sidebar, keeping all foreground text unchanged.

**Architecture:** Add a `panel-bg` theme role (deep teal), teach `Get-GenAIThemeColorMap` to emit a *background* SGR for `*-bg` roles, add a pure `Add-GenAITuiPanelBackground` helper that injects a persistent background into an already-colored row, and call it from the two pure renderers (`Format-GenAITuiHeaderPanel`, the sidebar compose in `Get-GenAITuiFrame`).

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+**; **ASCII-only** source; **UTF-8 without BOM** (don't add/strip).
- **`panel-bg` role**, default deep teal **`@(14,59,59)`** (`#0E3B3B`). `mono` and `high-contrast` define a **neutral `@(0,0,0)`**; `nord`/`solarized-dark` inherit the teal via `Resolve-GenAITheme`.
- **`*-bg` roles emit a background SGR** in `Get-GenAIThemeColorMap`: truecolor → `48;2;r;g;b`; canonical-RGB → `<4-bit fg code> + 10`; else → `<nearest-16 fg code> + 10`. (Fg codes are `30-37`/`90-97`, so `+10` gives valid backgrounds `40-47`/`100-107`.)
- **Tint only** the header panel and the session sidebar cells. Do **not** tint the chat viewport, status row, input row, autocomplete popup, or the `│` separator. Do **not** tint focused (inverse-video) sidebar rows.
- **Regression guard:** when the color map has no `panel-bg`, both renderers emit byte-identical output to today.
- **Note (honest degradation):** `#0E3B3B` quantizes nearest-16 to **Black** (`40`), so on non-truecolor hosts the tint is ~invisible on a dark terminal. The user's Windows Terminal is truecolor, where the exact teal renders. This is acceptable; not a bug to fix.
- Pure renderers only; native draw path untouched. Full Pester suite + lint **0 Error-severity**.
- Each task ends with a commit; subagent task commits carry **no** Co-Authored-By trailer.

## File Structure

- `Private/Get-GenAIThemeColorMap.ps1` — add the `*-bg` → background branch. (Task 1)
- `Private/Get-GenAIThemeRegistry.ps1` — add `panel-bg` to `default` (teal) + `mono`/`high-contrast` (neutral). (Task 2)
- `Private/Add-GenAITuiPanelBackground.ps1` — **new** pure helper. (Task 3)
- `Private/Format-GenAITuiHeaderPanel.ps1` — apply the helper to the 5 header rows. (Task 4)
- `Private/Get-GenAITuiFrame.ps1` — apply the helper to the sidebar cells in `$composeRow`. (Task 5)
- Tests: `Private.ThemeColorMap.Tests.ps1` (T1), `Private.ThemeRegistry.Tests.ps1` (T2), **new** `Private.TuiPanelBackground.Tests.ps1` (T3), `Private.HeaderPanel.Tests.ps1` (T4), `Private.TuiFrame.Tests.ps1` (T5).
- `CLAUDE.md` — one-line note. (Task 6)

---

### Task 1: Background SGR for `*-bg` roles in the color map

**Files:**
- Modify: `Private/Get-GenAIThemeColorMap.ps1` (the `foreach ($role …)` loop)
- Test: `tests/Private.ThemeColorMap.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAIThemeColorMap` maps a role whose name ends in `-bg` to a background SGR substring (`48;2;r;g;b` / `<fg>+10`); non-`-bg` roles are unchanged.

- [ ] **Step 1: Add the failing tests**

Append inside the `Describe 'Get-GenAIThemeColorMap'` block in `tests/Private.ThemeColorMap.Tests.ps1`:

```powershell
    It 'emits a 48;2 background for a non-canonical -bg role on truecolor' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'panel-bg' = @(14,59,59) } }
            (Get-GenAIThemeColorMap -Theme $t -TrueColor)['panel-bg'] | Should -Be '48;2;14;59;59'
        }
    }
    It 'derives a 4-bit background (canonical fg + 10) for a canonical -bg role' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'panel-bg' = @(0,255,255) } }   # Cyan, fg 96
            (Get-GenAIThemeColorMap -Theme $t -TrueColor)['panel-bg'] | Should -Be '106'
        }
    }
    It 'degrades a non-canonical -bg role to nearest-16 background (fg + 10) when not truecolor' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'panel-bg' = @(14,59,59) } }   # nearest-16 Black (30)
            (Get-GenAIThemeColorMap -Theme $t -TrueColor:$false)['panel-bg'] | Should -Be '40'
        }
    }
    It 'still emits a foreground SGR for a non -bg role' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'code' = @(14,59,59) } }
            (Get-GenAIThemeColorMap -Theme $t -TrueColor)['code'] | Should -Be '38;2;14;59;59'
        }
    }
```

- [ ] **Step 2: Run them; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ThemeColorMap.Tests.ps1 -Output Detailed"`
Expected: the three `-bg` cases FAIL (today a `-bg` role emits a foreground `38;2;…` / 4-bit fg code).

- [ ] **Step 3: Add the `-bg` branch**

In `Private/Get-GenAIThemeColorMap.ps1`, replace the role loop:

```powershell
    foreach ($role in $Theme.Roles.Keys) {
        $rgb = @($Theme.Roles[$role]); $key = ($rgb -join ',')
        if ($canon.ContainsKey($key)) {
            $map[[string]$role] = [string]$canon[$key]
        } elseif ($TrueColor) {
            $map[[string]$role] = '38;2;' + [int]$rgb[0] + ';' + [int]$rgb[1] + ';' + [int]$rgb[2]
        } else {
            $map[[string]$role] = [string]([int](ConvertTo-GenAINearest16 -Rgb $rgb).Sgr)
        }
    }
```

with:

```powershell
    foreach ($role in $Theme.Roles.Keys) {
        $rgb = @($Theme.Roles[$role]); $key = ($rgb -join ',')
        $isBg = ([string]$role).EndsWith('-bg')   # *-bg roles emit a BACKGROUND SGR (fg + 10 / 48;2)
        if ($canon.ContainsKey($key)) {
            $code = [int]$canon[$key]
            $map[[string]$role] = if ($isBg) { [string]($code + 10) } else { [string]$code }
        } elseif ($TrueColor) {
            $lead = if ($isBg) { '48;2;' } else { '38;2;' }
            $map[[string]$role] = $lead + [int]$rgb[0] + ';' + [int]$rgb[1] + ';' + [int]$rgb[2]
        } else {
            $n16 = [int](ConvertTo-GenAINearest16 -Rgb $rgb).Sgr
            $map[[string]$role] = if ($isBg) { [string]($n16 + 10) } else { [string]$n16 }
        }
    }
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ThemeColorMap.Tests.ps1 -Output Detailed"`
Expected: PASS (all cases, incl. the 4 originals).

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAIThemeColorMap.ps1 tests/Private.ThemeColorMap.Tests.ps1
git commit -m "feat: theme color map emits background SGR for -bg roles"
```

---

### Task 2: Add the `panel-bg` theme role

**Files:**
- Modify: `Private/Get-GenAIThemeRegistry.ps1` (`default`, `mono`, `high-contrast` Roles)
- Test: `tests/Private.ThemeRegistry.Tests.ps1`

**Interfaces:**
- Produces: `default.Roles['panel-bg'] == @(14,59,59)`; `mono`/`high-contrast` `panel-bg == @(0,0,0)`; `nord`/`solarized-dark` inherit `@(14,59,59)` via `Resolve-GenAITheme`.

- [ ] **Step 1: Add the failing tests**

Append inside `Describe 'Get-GenAIThemeRegistry'` in `tests/Private.ThemeRegistry.Tests.ps1`:

```powershell
    It 'default defines panel-bg as deep teal' {
        InModuleScope PowerGenAI {
            (Get-GenAIThemeRegistry)['default'].Roles['panel-bg'] | Should -Be @(14,59,59)
        }
    }
    It 'mono and high-contrast define a neutral (black) panel-bg' {
        InModuleScope PowerGenAI {
            (Get-GenAIThemeRegistry)['mono'].Roles['panel-bg'] | Should -Be @(0,0,0)
            (Get-GenAIThemeRegistry)['high-contrast'].Roles['panel-bg'] | Should -Be @(0,0,0)
        }
    }
    It 'nord and solarized-dark inherit panel-bg from default' {
        InModuleScope PowerGenAI {
            (Resolve-GenAITheme -Name 'nord').Roles['panel-bg'] | Should -Be @(14,59,59)
            (Resolve-GenAITheme -Name 'solarized-dark').Roles['panel-bg'] | Should -Be @(14,59,59)
        }
    }
```

- [ ] **Step 2: Run them; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ThemeRegistry.Tests.ps1 -Output Detailed"`
Expected: FAIL — `panel-bg` is not defined yet.

- [ ] **Step 3: Add `panel-bg` to the three themes**

In `Private/Get-GenAIThemeRegistry.ps1`:

In the `$default` `Roles` hashtable, add (e.g. after the `gradient-*` lines):
```powershell
            'panel-bg' = @(14,59,59)
```
In the `$mono` `Roles` hashtable, add:
```powershell
            'panel-bg' = @(0,0,0)
```
In the `$hc` `Roles` hashtable, add:
```powershell
            'panel-bg' = @(0,0,0)
```
(Leave `$nord` and `$sol` without `panel-bg`; they inherit the default via `Resolve-GenAITheme`.)

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ThemeRegistry.Tests.ps1 -Output Detailed"`
Expected: PASS. (The pre-existing "default defines every role" test lists 20 roles and is unaffected by the extra `panel-bg`.)

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAIThemeRegistry.ps1 tests/Private.ThemeRegistry.Tests.ps1
git commit -m "feat: add panel-bg theme role (deep teal default; neutral for mono/high-contrast)"
```

---

### Task 3: `Add-GenAITuiPanelBackground` helper

**Files:**
- Create: `Private/Add-GenAITuiPanelBackground.ps1`
- Test: `tests/Private.TuiPanelBackground.Tests.ps1` (create)

**Interfaces:**
- Produces: `Add-GenAITuiPanelBackground -Row <string> -BgCode <string>` → the row with `BgCode` set at the start, re-asserted after every `ESC[0m`, and a final `ESC[0m`. Empty `BgCode` → row unchanged.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.TuiPanelBackground.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Add-GenAITuiPanelBackground' {
    It 'returns the row unchanged when BgCode is empty' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $row = "$e[96mhi$e[0m"
            Add-GenAITuiPanelBackground -Row $row -BgCode '' | Should -BeExactly $row
        }
    }
    It 'opens the background, re-asserts it after each reset, and closes' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $row = "$e[96mAB$e[0m$e[90mCD$e[0m"
            $out = Add-GenAITuiPanelBackground -Row $row -BgCode '48;2;14;59;59'
            $out | Should -BeExactly "$e[48;2;14;59;59m$e[96mAB$e[0m$e[48;2;14;59;59m$e[90mCD$e[0m$e[48;2;14;59;59m$e[0m"
        }
    }
    It 'leaves the foreground sequences and visible text intact' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $row = "$e[96mPowerGenAI$e[0m"
            $out = Add-GenAITuiPanelBackground -Row $row -BgCode '40'
            $out | Should -Match ([regex]::Escape("$e[96mPowerGenAI"))
            ($out -replace "$e\[[0-9;]*m", '') | Should -Be 'PowerGenAI'
        }
    }
}
```

- [ ] **Step 2: Run it; confirm it FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiPanelBackground.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not defined.

- [ ] **Step 3: Create the helper**

Create `Private/Add-GenAITuiPanelBackground.ps1`:

```powershell
function Add-GenAITuiPanelBackground {
    <#
    .SYNOPSIS
        Wraps an already-colored TUI row so a background SGR persists across the whole row.
    .DESCRIPTION
        Pure. Given a composed row (foreground ANSI segments separated by ESC[0m resets) and a
        background SGR substring (e.g. '48;2;14;59;59' or '40'), returns the row with the background set
        at the start and re-asserted after every ESC[0m (which would otherwise clear it), then a final
        ESC[0m. Foreground sequences are left untouched, so the row's text colors are unchanged. An
        empty BgCode returns the row unchanged (the no-tint regression path).
    .PARAMETER Row
        The composed, foreground-colored row string.
    .PARAMETER BgCode
        The background SGR substring (between ESC[ and m). Empty -> no change.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Row = '', [string]$BgCode = '')
    if ([string]::IsNullOrEmpty($BgCode)) { return $Row }
    $e = [char]27
    $open = "$e[" + $BgCode + 'm'
    $reset = "$e[0m"
    return $open + ($Row -replace [regex]::Escape($reset), ($reset + $open)) + $reset
}
```

- [ ] **Step 4: Run it; confirm it PASSES**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiPanelBackground.Tests.ps1 -Output Detailed"`
Expected: PASS (3/3).

- [ ] **Step 5: Commit**

```bash
git add Private/Add-GenAITuiPanelBackground.ps1 tests/Private.TuiPanelBackground.Tests.ps1
git commit -m "feat: add Add-GenAITuiPanelBackground row-tint helper"
```

---

### Task 4: Tint the header panel

**Files:**
- Modify: `Private/Format-GenAITuiHeaderPanel.ps1`
- Test: `tests/Private.HeaderPanel.Tests.ps1`

**Interfaces:**
- Consumes: `Add-GenAITuiPanelBackground` (Task 3); `$ColorMap['panel-bg']` (Tasks 1+2).
- Produces: every header row carries the panel background when `panel-bg` is in `ColorMap`; unchanged otherwise.

- [ ] **Step 1: Add the failing tests**

Append inside `Describe 'Format-GenAITuiHeaderPanel'` in `tests/Private.HeaderPanel.Tests.ps1`:

```powershell
    It 'tints every row with the panel background when panel-bg is in the color map' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $cm = $script:cm.Clone(); $cm['panel-bg'] = '48;2;14;59;59'
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $cm -LogoCols 10)
            foreach ($r in $rows) { $r | Should -Match ([regex]::Escape("$e[48;2;14;59;59m")) }
            $rows[0] | Should -Match ([regex]::Escape("$e[96m") + 'PowerGenAI')   # fg preserved
            ($rows[0] -replace "$e\[[0-9;]*m", '').Length | Should -Be 70          # width preserved
        }
    }
    It 'adds no background when the color map has no panel-bg (regression guard)' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            foreach ($r in $rows) { $r | Should -Not -Match '48;2;' }
        }
    }
```

- [ ] **Step 2: Run them; confirm the tint test FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HeaderPanel.Tests.ps1 -Output Detailed"`
Expected: the tint test FAILS (no bg yet); the regression test and all originals PASS.

- [ ] **Step 3: Apply the panel background to both return paths**

In `Private/Format-GenAITuiHeaderPanel.ps1`, just after `$W = [Math]::Max(8, $Width)` add:

```powershell
    $panelBg = [string]$ColorMap['panel-bg']
    $applyBg = {
        param($rs)
        if (-not [string]::IsNullOrEmpty($panelBg)) {
            for ($i = 0; $i -lt $rs.Count; $i++) { $rs[$i] = Add-GenAITuiPanelBackground -Row $rs[$i] -BgCode $panelBg }
        }
        $rs.ToArray()
    }
```

Then change the small-width early return:
```powershell
        while ($rows.Count -lt 5) { $rows.Add((& $wrap 'header-meta' (& $padPlain ''))) }
        return $rows.ToArray()
```
to:
```powershell
        while ($rows.Count -lt 5) { $rows.Add((& $wrap 'header-meta' (& $padPlain ''))) }
        return (& $applyBg $rows)
```

And change the final return:
```powershell
    return $rows.ToArray()
```
to:
```powershell
    return (& $applyBg $rows)
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HeaderPanel.Tests.ps1 -Output Detailed"`
Expected: PASS (tint + regression + all originals).

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAITuiHeaderPanel.ps1 tests/Private.HeaderPanel.Tests.ps1
git commit -m "feat: tint the TUI header panel with panel-bg"
```

---

### Task 5: Tint the session sidebar

**Files:**
- Modify: `Private/Get-GenAITuiFrame.ps1` (the `$composeRow` scriptblock + a `$panelBg` lookup)
- Test: `tests/Private.TuiFrame.Tests.ps1`

**Interfaces:**
- Consumes: `Add-GenAITuiPanelBackground` (Task 3); `$colorMap['panel-bg']` (Tasks 1+2).
- Produces: sidebar (non-inverse) cells carry the panel background when `panel-bg` is set; the chat content half, the `│` separator, and inverse rows are not tinted.

- [ ] **Step 1: Add the failing tests**

Append inside `Describe 'Get-GenAITuiFrame session sidebar'` in `tests/Private.TuiFrame.Tests.ps1`:

```powershell
    It 'tints the sidebar cells with panel-bg but not the chat content half' {
        InModuleScope PowerGenAI {
            $script:sf.ColorMap = @{ 'header-title'='96'; 'header-meta'='90'; 'separator'='90'; 'text'='37'; 'notice-dim'='90'; 'status'='90'; 'input'='37'; 'panel-bg'='48;2;14;59;59' }
            $f = Get-GenAITuiFrame -State $script:sf
            $sep = [char]0x2502
            foreach ($r in $f.Rows[5..9]) {
                $idx = $r.IndexOf($sep)
                $idx | Should -BeGreaterThan -1
                $r.Substring(0, $idx)  | Should -Not -Match '48;2;14;59;59'   # content half untinted
                $r.Substring($idx)     | Should -Match '48;2;14;59;59'         # sidebar half tinted
            }
        }
    }
    It 'leaves the sidebar untinted when the color map has no panel-bg' {
        InModuleScope PowerGenAI {
            $script:sf.ColorMap = @{ 'header-title'='96'; 'header-meta'='90'; 'separator'='90'; 'text'='37'; 'notice-dim'='90'; 'status'='90'; 'input'='37' }
            $f = Get-GenAITuiFrame -State $script:sf
            ($f.Rows -join "`n") | Should -Not -Match '48;2;'
        }
    }
```

- [ ] **Step 2: Run them; confirm the tint test FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"`
Expected: the tint test FAILS (sidebar not tinted yet); the no-panel test and all originals PASS.

- [ ] **Step 3: Apply the panel background to the sidebar cells**

In `Private/Get-GenAITuiFrame.ps1`, just after the `$colorMap = …` assignment (the line beginning `$colorMap = if ($State.ColorMap)`) add:

```powershell
    $panelBg = [string]$colorMap['panel-bg']
```

Then replace the `$composeRow` scriptblock:

```powershell
    $composeRow = { param([int]$v, [string]$contentColored)
        if (-not $split) { return $contentColored }
        $side = $sideRows[$v]
        $sideColored = if ([bool]$side.Inverse) { "$e[7m" + [string]$side.Text + "$e[0m" } else { & $colorRow ([string]$side.Text) ([string]$side.Color) }
        return $contentColored + $sepColored + $sideColored
    }
```

with:

```powershell
    $composeRow = { param([int]$v, [string]$contentColored)
        if (-not $split) { return $contentColored }
        $side = $sideRows[$v]
        $sideColored = if ([bool]$side.Inverse) { "$e[7m" + [string]$side.Text + "$e[0m" } else { & $colorRow ([string]$side.Text) ([string]$side.Color) }
        # Tint the sidebar panel (not the chat content, the separator, or focused inverse rows).
        if (-not [string]::IsNullOrEmpty($panelBg) -and -not [bool]$side.Inverse) {
            $sideColored = Add-GenAITuiPanelBackground -Row $sideColored -BgCode $panelBg
        }
        return $contentColored + $sepColored + $sideColored
    }
```

- [ ] **Step 4: Run them; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"`
Expected: PASS (tint + no-panel + all originals, including 'byte-identical when the panel is hidden').

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiFrame.ps1 tests/Private.TuiFrame.Tests.ps1
git commit -m "feat: tint the TUI session sidebar with panel-bg"
```

---

### Task 6: Doc note + full suite + lint

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: Note the panel background in CLAUDE.md**

In `CLAUDE.md`, in the Themes paragraph (the "semantic-role color model" sentence that lists example roles `heading`, `code`, `glyph-ok`, …), add `panel-bg` to the example role list and a short clause that the TUI header panel + session sidebar render a deep-teal `panel-bg` background (truecolor; degrades to neutral on non-truecolor). Keep it to one sentence, matching the file's terse style. Do not touch `docs/superpowers/**`.

- [ ] **Step 2: Full suite**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Test"`
Expected: 0 failures (baseline + the new `panel-bg`/header/sidebar cases).

- [ ] **Step 3: Lint**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Lint"`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable).

- [ ] **Step 4: Commit**

```bash
git add CLAUDE.md
git commit -m "docs: note the deep-teal panel-bg behind the TUI header and sidebar"
```

---

## Self-Review

**1. Spec coverage:**
- `panel-bg` role, deep teal default, mono/high-contrast neutral, nord/solarized inherit → Task 2. ✅
- `*-bg` → background SGR (truecolor `48;2`, canonical/nearest-16 `+10`) → Task 1. ✅
- Tint header panel → Task 4; tint sidebar cells (not separator/inverse/content) → Task 5. ✅
- Persistent-background helper (re-assert after resets; fg untouched) → Task 3. ✅
- Regression guard (no panel-bg ⇒ unchanged) → Task 4 + Task 5 explicit tests. ✅
- Viewport/status/input untinted → Task 5's "content half untinted" + no-panel test (those rows never call the sidebar/header tint). ✅
- Non-truecolor degradation documented → Global Constraints + Task 6 doc note. ✅
- Pure renderers, full suite + lint → Task 6. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Every code step shows exact before/after; the CLAUDE.md step is prose because the surrounding sentence varies, but names the exact role and the one-sentence content.

**3. Type/name consistency:** `panel-bg` role string identical across Tasks 1/2/4/5. `Add-GenAITuiPanelBackground -Row -BgCode` defined in Task 3, called identically in Tasks 4/5. `$ColorMap['panel-bg']`/`$colorMap['panel-bg']` lookups match the map keys produced in Task 1. Background SGR forms (`48;2;r;g;b`, `<fg>+10`) consistent between Task 1's emission and Tasks 3/4/5's consumption.

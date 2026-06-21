# Header Polish Round 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Recolor the Sixel robot to the wordmark's cyan/magenta (two-tone) and tighten the header panel from 6 rows to 5 (drop the bottom blank gap).

**Architecture:** A static palette swap in Get-GenAITuiLogo; and a header-height change (6→5) centralized in Get-GenAITuiHeaderHeight that the frame/event/reducer already derive from, plus the panel renderer emitting 5 rows.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Pure helpers stay pure. Box-drawing + `[~_~]` are literal — write files UTF-8.
- **Two-tone logo palette (static):** chassis `R = @(212,59,180)` magenta; LEDs `C = @(59,194,212)` cyan; eyes `G = @(136,127,196)` blend. Scale 4 / Cols 13 unchanged.
- **Panel = 5 rows.** `Get-GenAITuiHeaderHeight` returns **5**; the panel emits 5 rows; the frame/event/reducer derive viewport geometry from the constant (`viewH = H-7`, mouse `viewTop = 6`).
- **No other header change** (titlebar, info reflow, battery span, gradient wordmark, fallbacks stay as-is). Each header row still exactly `Width` visible chars.
- **Scope: TUI header only.**
- **Lint:** `Invoke-ScriptAnalyzer -Path ./<file> -Settings ./PSScriptAnalyzerSettings.psd1` → 0 Errors.
- **One commit per task**, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
  `git add` impl + test files; verify `git show --stat HEAD`.
- Run one test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`

## File Structure

- `Private/Get-GenAITuiLogo.ps1` (modify) — palette swap.
- `Private/Get-GenAITuiHeaderHeight.ps1` (modify) — 6 → 5.
- `Private/Format-GenAITuiHeaderPanel.ps1` (modify) — emit 5 rows.
- Tests: `tests/Private.Sixel.Tests.ps1` (palette values), `tests/Private.HeaderPanel.Tests.ps1` (5 rows + row indices), `tests/Private.TuiFrame.Tests.ps1`, `tests/Private.TuiEvents.Tests.ps1`, `tests/Private.TuiState.Tests.ps1` (geometry offsets), plus any other geometry-dependent TUI test the suite flags.

---

### Task 1: Two-tone logo palette

**Files:**
- Modify: `Private/Get-GenAITuiLogo.ps1`
- Test: `tests/Private.Sixel.Tests.ps1`

**Interfaces:**
- `Get-GenAITuiLogo -> @{ Sixel; Cols=13 }` — same shape, new palette colors (magenta chassis / cyan LEDs / purple-blend eyes). Scale 4, raster 96×56, 3 color registers — unchanged.

- [ ] **Step 1: Update the palette-value test.** In `tests/Private.Sixel.Tests.ps1`, the `'encodes the v5 palette values'` test asserts the old sixel-scaled RGB for the three registers (color index is sorted-key order: C=#0, G=#1, R=#2). Replace its three assertions with the new palette's scaled values (sixel scales each channel `round(v*100/255)`):
  - C `@(59,194,212)` → `23;76;83` (unchanged)
  - G `@(136,127,196)` → `53;50;77`
  - R `@(212,59,180)` → `83;23;71`

  Change the test body to:
```powershell
    It 'encodes the cyan/magenta palette values' {
        InModuleScope PowerGenAI {
            $script:genAITuiLogoSixel = $null
            $s = (Get-GenAITuiLogo).Sixel
            $s | Should -Match ([regex]::Escape('#0;2;23;76;83'))    # C  cyan #3BC2D4
            $s | Should -Match ([regex]::Escape('#1;2;53;50;77'))    # G  blend #887FC4
            $s | Should -Match ([regex]::Escape('#2;2;83;23;71'))    # R  magenta #D43BB4
        }
    }
```
(The `'returns the cached mascot sixel with structural integrity'` test — Cols 13, raster 96;56, 3 registers, cached — is unchanged; leave it.)

- [ ] **Step 2: Run → FAIL** (old palette values).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Sixel.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Swap the palette.** In `Private/Get-GenAITuiLogo.ps1`, change the `$script:GenAITuiLogoPalette` definition from:
```powershell
$script:GenAITuiLogoPalette = @{
    R = @(226, 75, 74)
    C = @(59, 194, 212)
    G = @(30, 107, 120)
}
```
to:
```powershell
$script:GenAITuiLogoPalette = @{
    R = @(212, 59, 180)   # chassis -> magenta (wordmark gradient-to)
    C = @(59, 194, 212)   # LEDs    -> cyan    (wordmark gradient-from)
    G = @(136, 127, 196)  # eyes    -> cyan/magenta blend
}
```
(If the CBH or a nearby comment names the old colors — "chassis red, LED cyan, eye-glow teal" — update it to the new cyan/magenta scheme.)

- [ ] **Step 4: Run → PASS** (both Get-GenAITuiLogo tests + the ConvertTo-GenAISixel tests). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiLogo.ps1 tests/Private.Sixel.Tests.ps1
git commit -m "feat: recolor the Sixel logo two-tone cyan/magenta to match the wordmark

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 2: Panel 6 → 5 rows (drop the bottom gap)

**Files:**
- Modify: `Private/Get-GenAITuiHeaderHeight.ps1`, `Private/Format-GenAITuiHeaderPanel.ps1`
- Test: `tests/Private.HeaderPanel.Tests.ps1`, `tests/Private.TuiFrame.Tests.ps1`, `tests/Private.TuiEvents.Tests.ps1`, `tests/Private.TuiState.Tests.ps1`, plus any other geometry-dependent TUI test the full suite flags.

**Interfaces:**
- `Get-GenAITuiHeaderHeight -> 5` (was 6). `Format-GenAITuiHeaderPanel` returns exactly 5 rows: titlebar, logo+infoA, logo+infoB, logo+blank-info, bottom border. Frame/event/reducer derive `viewH = H - 5 - 2 = H-7` and mouse `viewTop = 5+1 = 6` from the constant.

**Geometry rules (apply in code AND tests), header height hh = 5:**
- Frame rows (0-based): header = `0..4`; viewport = `5..(Height-3)` (count = `Height-7`); status = `Height-2`; input = `Height-1`.
- `viewH = max(8, Height) - 5 - 2`.
- Mouse: first viewport screen row is `6` (1-based) ⇒ `MouseY = 5`; `viewTop = 6`.
- For viewport tests, `Height = 14` ⇒ `viewH = 7`, viewport indices `5..11`, status `12`, input `13`.

- [ ] **Step 1: Change the constant.** In `Private/Get-GenAITuiHeaderHeight.ps1`, change `return 6` to `return 5`, and update the CBH ("6-row" → "5-row").

- [ ] **Step 2: Emit 5 rows in `Format-GenAITuiHeaderPanel.ps1`.** READ the file. (a) The narrow-fallback pad loop `while ($rows.Count -lt 6)` → `while ($rows.Count -lt 5)`. (b) Replace the FIVE content/border rows (the current Row 1 blank, Row 2 logo+infoA, Row 3 logo+infoB, Row 4 blank, Row 5 bottom-border `$rows.Add(...)` calls) with these FOUR:
```powershell
    # Row 1: logo line 1 + info line A
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = $mascotRole; T = $logo1 }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit $lineA) }, @{ R = 'separator'; T = '│' }
    )))
    # Row 2: logo line 2 + info line B (+ battery span)
    $rows.Add((& $render (@(
        @{ R = 'separator'; T = '│ ' }, @{ R = $mascotRole; T = $logo2 }, @{ R = 'separator'; T = ' ' }
    ) + $infoSegs + @(@{ R = 'separator'; T = '│' }))))
    # Row 3: logo line 3 (blank) + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $logoBlank }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 4: outer bottom border
    $rows.Add((& $render @(@{ R = 'separator'; T = ('└' + ('─' * ($W - 2)) + '┘') })))
```
(This drops the old leading blank-info row and the old trailing blank gap row; info A/B move up to rows 1–2, the logo's third row sits on row 3 with blank info, bottom border on row 4. `$logoBlank`, `$logo1`, `$logo2`, `$mascotRole`, `$infoSegs`, `$lineA`, `$fit` are all already defined above this block — unchanged. Update the function's `.DESCRIPTION` "6 rows"→"5 rows" and the row map.)

- [ ] **Step 3: Run the HeaderPanel tests → FAIL (still 6 rows / old indices).** Update `tests/Private.HeaderPanel.Tests.ps1` to the 5-row layout:
  - The width/count test: `$rows.Count | Should -Be 6` → `Should -Be 5` (and the narrow-fallback test's `Should -Be 6` → `Should -Be 5`); keep the per-row `Width` assertions (now over 5 rows).
  - Header-content rows: `lineA`/`Model:` is now on `Rows[1]` (was Rows[2]); `lineB`/battery on `Rows[2]` (was Rows[3]); bottom border on `Rows[4]` (was Rows[5]). Re-point any index-specific assertions (e.g. the battery-span test asserting `Rows[3]` → `Rows[2]`; the gradient test still targets `Rows[0]`).
  - The "exactly one outer ┌ and one └" test still holds (still one outer frame) — keep it.

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HeaderPanel.Tests.ps1 -Output Detailed"` → PASS.

- [ ] **Step 4: Re-point the geometry tests.** Run the full suite; the frame/event/reducer tests (set for header=6 in the prior feature) now fail on the new offsets. Update them per the geometry rules above:
  - **`tests/Private.TuiFrame.Tests.ps1`:** header content now on `Rows[0..4]`; viewport rows now start at index `5` (were `6`). At `Height = 14`: viewport `Rows[5..11]`, status `Rows[12]`, input `Rows[13]`. Re-point viewport/status/input index assertions accordingly. (Battery/gradient header assertions follow the HeaderPanel row moves: info on Rows[1]/[2].)
  - **`tests/Private.TuiEvents.Tests.ps1`:** mouse first viewport row is now `MouseY = 5` (was 6); header-band `MouseY < 5` → None. Update those values.
  - **`tests/Private.TuiState.Tests.ps1`:** scroll/window math uses `viewH = Height-7` (was Height-8). Recompute expected offsets (page size, clamp, anchor/focus lines) for `Height = 14` ⇒ `viewH = 7`.
  - Any other failing TUI test (e.g. `Private.TuiSelection.Tests.ps1`, `Private.TuiStateShadow.Tests.ps1`) → same rules.

- [ ] **Step 5: Verify.**
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed (report the count).
Lint the two impl files → 0 Errors.

- [ ] **Step 6: Commit**

```bash
git add Private/Get-GenAITuiHeaderHeight.ps1 Private/Format-GenAITuiHeaderPanel.ps1 tests/Private.HeaderPanel.Tests.ps1 tests/Private.TuiFrame.Tests.ps1 tests/Private.TuiEvents.Tests.ps1 tests/Private.TuiState.Tests.ps1
# include any other test files you had to update:
git add -A
git commit -m "feat: tighten the header panel to 5 rows (drop the bottom blank gap)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

## Self-Review

**1. Spec coverage:**
- Two-tone logo palette (chassis magenta / LEDs cyan / eyes blend) → Task 1. ✅
- Panel 6→5 rows (drop bottom gap), geometry via the constant, viewport gains a row → Task 2. ✅
- Sixel position unchanged ([2;3H]); per-row width math unchanged → Task 2 (no Show-GenAITuiLogo change needed). ✅
- No other header change → respected. ✅
- Scope = TUI header only; Private/ → deploy boundary respected. ✅

**2. Placeholder scan:** No TBD/vague code steps. Task 2's geometry test re-point is mechanical, bounded by explicit rules + the prior 3→6 precedent. ✅

**3. Type consistency:** `Get-GenAITuiHeaderHeight -> 5` (Task 2) is the single source the frame/event/reducer already consume (no signature change). `Format-GenAITuiHeaderPanel` row count (5) matches the constant. The palette keys `R`/`C`/`G` (Task 1) match the bitmap chars in `$GenAITuiLogoBitmap`. The sixel-scaled values (`round(v*100/255)`) in the Task 1 test match `ConvertTo-GenAISixel`'s encoding. Logo region helpers (`$logo1`/`$logo2`/`$logoBlank`/`$mascotRole`/`$infoSegs`) reused unchanged in Task 2's new rows. ✅

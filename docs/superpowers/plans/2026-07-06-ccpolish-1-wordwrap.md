# CC-Polish 1: Word-Boundary Wrapping Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Output lines wrap at word boundaries (not mid-word) everywhere in the TUI, and the scrolled-up anchor bump counts real wrapped rows.

**Architecture:** One pure choke point — `Get-GenAITuiVisualRowsForLine` — produces every visual row (render, selection mapping, incremental cache all delegate to it), so the word-boundary rule lands in exactly one loop. `Add-GenAITuiLine`'s scroll bump switches from a `ceiling(len/width)` estimate to the real splitter count (mandatory: word wrap can produce MORE rows than the estimate).

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Edited files stay **pure ASCII** (no literal non-ASCII; this SP adds no glyphs).
- **No execution, no AI, no gates, no writes** — a pure wrapping-rule change + a counting fix.
- **The visual-row contract is sacred:** rows stay `@{ LineIndex; CharStart; Length; Text; Color; Segments? }` where `CharStart`/`Length` index into the LOGICAL line text — mouse selection maps through `ConvertTo-GenAITuiBufferPosition` and MUST keep working. The break-space is *consumed* (not rendered): the next row's `CharStart` skips it, which is valid because selection extraction works on logical positions.
- **Word-boundary rule (exact):** when the remaining text exceeds `Width`, look at the window of `Width + 1` chars from the current position; break at the LAST space in that window (`len = breakIdx` chars, excluding the space; consume `breakIdx + 1`). A space at window index `Width` means a word ends exactly at the width — full-width row, space consumed. If the last space is at window index 0 or there is no space, HARD-break at `Width` (unbreakable token — same as today). Text whose remainder fits (`<= Width`) is emitted whole, trailing spaces included. Empty text still emits one empty row.
- Existing wrap/cache/selection tests that assert MID-WORD slicing of spaced text must be updated to the word-boundary expectation — update expectations only, never weaken the `CharStart`/`Length` mapping invariants or space-free-string cases (those behave identically).
- Subagent task commits omit the Co-Authored-By trailer.

---

## File Structure

- **Modify** `Private/ConvertTo-GenAITuiVisualLine.ps1` — the wrap loop in `Get-GenAITuiVisualRowsForLine` only.
- **Modify** `Private/Add-GenAITuiLine.ps1` — the scroll-bump block.
- **Test** `tests/Private.TuiWordWrap.Tests.ps1` (new) + updates to existing wrap-asserting tests.
- **Modify** `CLAUDE.md` (one phrase, Task 2).

---

## Task 1: Word-boundary rule in `Get-GenAITuiVisualRowsForLine`

**Files:** Modify `Private/ConvertTo-GenAITuiVisualLine.ps1:34-41`. Create `tests/Private.TuiWordWrap.Tests.ps1`. Possibly update existing tests (Step 4).

**Interfaces:**
- Produces: same function signature/row shape; only row boundaries change for spaced text.

- [ ] **Step 1: Write the failing tests** — create `tests/Private.TuiWordWrap.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiVisualRowsForLine word wrapping' {
    It 'breaks at the last space instead of mid-word' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'alpha beta gamma'; Color = 'text' } -LineIndex 0 -Width 12)
            $rows.Count | Should -Be 2
            $rows[0].Text | Should -Be 'alpha beta'    # break at the space before gamma
            $rows[1].Text | Should -Be 'gamma'
            $rows[0].CharStart | Should -Be 0
            $rows[0].Length | Should -Be 10
            $rows[1].CharStart | Should -Be 11          # the break space is consumed
            $rows[1].Length | Should -Be 5
        }
    }
    It 'a word ending exactly at the width fills the row and consumes the following space' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'abcde xyz'; Color = 'text' } -LineIndex 0 -Width 5)
            $rows[0].Text | Should -Be 'abcde'
            $rows[1].Text | Should -Be 'xyz'
            $rows[1].CharStart | Should -Be 6
        }
    }
    It 'hard-breaks an unbreakable token longer than the width' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = ('x' * 25); Color = 'text' } -LineIndex 0 -Width 10)
            $rows.Count | Should -Be 3
            $rows[0].Text | Should -Be ('x' * 10)
            $rows[2].Text | Should -Be ('x' * 5)
            $rows[1].CharStart | Should -Be 10           # contiguous mapping when hard-breaking
        }
    }
    It 'text that fits is emitted whole, trailing spaces included' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'short  '; Color = 'text' } -LineIndex 0 -Width 20)
            $rows.Count | Should -Be 1
            $rows[0].Text | Should -Be 'short  '
        }
    }
    It 'empty text still emits one empty row' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = ''; Color = 'text' } -LineIndex 3 -Width 10)
            $rows.Count | Should -Be 1
            $rows[0].Length | Should -Be 0
        }
    }
    It 'slices segment runs to the word-boundary rows preserving roles' {
        InModuleScope PowerGenAI {
            $line = @{ Text = 'bold text plus more'; Color = 'text'; Segments = @(
                @{ Text = 'bold text'; Color = 'heading' }, @{ Text = ' plus more'; Color = 'text' }) }
            $rows = @(Get-GenAITuiVisualRowsForLine -Line $line -LineIndex 0 -Width 14)
            $rows.Count | Should -Be 2
            $rows[0].Text | Should -Be 'bold text plus'
            $rows[1].Text | Should -Be 'more'
            # row 0 spans both runs; the second run's slice keeps its own role
            @($rows[0].Segments).Count | Should -Be 2
            @($rows[0].Segments)[0].Color | Should -Be 'heading'
            @($rows[1].Segments)[0].Text | Should -Be 'more'
        }
    }
    It 'a lone leading space with no later break hard-breaks (no empty visual rows)' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = (' ' + ('y' * 20)); Color = 'text' } -LineIndex 0 -Width 8)
            foreach ($r in $rows) { [int]$r.Length | Should -BeGreaterThan 0 }
            ($rows | ForEach-Object { $_.Text }) -join '' | Should -Be (' ' + ('y' * 20))
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiWordWrap.Tests.ps1 -Output Detailed"`
Expected: the spaced-text cases FAIL (current code slices mid-word: `'alpha beta g'`); the hard-break/empty/fits cases already pass.

- [ ] **Step 3: Implement** — in `Private/ConvertTo-GenAITuiVisualLine.ps1`, replace exactly this loop (currently lines 34-41):

```powershell
    $pos = 0
    while ($pos -lt $text.Length) {
        $len = [Math]::Min($Width, $text.Length - $pos)
        $row = @{ LineIndex = $LineIndex; CharStart = $pos; Length = $len; Text = $text.Substring($pos, $len); Color = $color }
        if ($segs) { $row.Segments = & $sliceSegs $pos $len }
        $rows.Add($row)
        $pos += $len
    }
```

with:

```powershell
    $pos = 0
    while ($pos -lt $text.Length) {
        $remaining = $text.Length - $pos
        if ($remaining -le $Width) {
            $len = $remaining
            $consume = $len
        } else {
            # Word boundary: break at the LAST space within the Width+1 window (a space at index
            # Width means a word ends exactly at the width). The break space is consumed, not
            # rendered - the next row's CharStart skips it, which selection mapping tolerates
            # because extraction works on logical positions. No space (or only a leading one):
            # hard-break the unbreakable token at Width, exactly as before.
            $window = $text.Substring($pos, $Width + 1)
            $break = $window.LastIndexOf(' ')
            if ($break -le 0) {
                $len = $Width
                $consume = $Width
            } else {
                $len = $break
                $consume = $break + 1
            }
        }
        $row = @{ LineIndex = $LineIndex; CharStart = $pos; Length = $len; Text = $text.Substring($pos, $len); Color = $color }
        if ($segs) { $row.Segments = & $sliceSegs $pos $len }
        $rows.Add($row)
        $pos += $consume
    }
```

No other change in the file (the `$sliceSegs` closure, empty-text branch, `ConvertTo-GenAITuiVisualLine`, and `ConvertTo-GenAITuiBufferPosition` are untouched — they all inherit the new boundaries automatically).

- [ ] **Step 4: Run the new tests, then sweep the existing wrap/cache/selection tests**

New file → all PASS. Then find and run every existing test that touches the wrap map:
`grep -l "VisualRowsForLine\|ConvertTo-GenAITuiVisualLine\|VisCache\|BufferPosition" tests/*.ps1` and run those files. Any failure that asserts a MID-WORD slice of spaced text is an expected-behavior change: update that assertion to the word-boundary expectation (keep the test's mapping/count invariants). Any OTHER failure — STOP and report (a real regression). Document every updated assertion in your report.

- [ ] **Step 5: Commit**

```bash
git add Private/ConvertTo-GenAITuiVisualLine.ps1 tests/Private.TuiWordWrap.Tests.ps1 tests/<any updated test files>
git commit -m "feat(tui): wrap output at word boundaries (single pure choke point)"
```

---

## Task 2: Real-count scroll bump + docs

**Files:** Modify `Private/Add-GenAITuiLine.ps1` (the scroll-bump block, lines 36-41, and the `$contentW` line 45), `CLAUDE.md`. Test: append to `tests/Private.TuiWordWrap.Tests.ps1`.

**Interfaces:**
- Consumes: Task 1's `Get-GenAITuiVisualRowsForLine` (word-boundary rows).

**Why mandatory:** the current bump estimates `ceiling(len / full-frame-Width)`. That is wrong twice: it uses the FULL width while the frame wraps at the (narrower) content width, and word wrapping can produce MORE rows than any ceiling estimate. A scrolled-up user would see the view creep.

- [ ] **Step 1: Write the failing test** — append to `tests/Private.TuiWordWrap.Tests.ps1`:

```powershell
Describe 'Add-GenAITuiLine scrolled-up anchor bump' {
    It 'bumps ScrollOffset by the REAL wrapped row count at the content width' {
        InModuleScope PowerGenAI {
            # Width 50 with a visible 28-col sidebar -> content width 21 (50 - 28 - 1); the
            # sidebar only splits at Width >= 50, so the fixture must be at least that wide.
            $state = @{
                Width = 50; Height = 24; Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 5; NewWhileScrolled = 0; LinesVersion = 0; VisCache = $null
                Selection = @{ Active = $false; Dragging = $false }
                SessionPanel = @{ Visible = $true; Width = 28 }
            }
            # 'aaaa bbbb cccc dddd eeee' (24 chars) at content width 21: word wrap -> 2 rows
            # ('aaaa bbbb cccc dddd' + 'eeee'); the old estimate ceiling(24/50) said 1.
            Add-GenAITuiLine -State $state -Text 'aaaa bbbb cccc dddd eeee' -Color 'text'
            $state.ScrollOffset | Should -Be 7
        }
    }
}
```

> If `Get-GenAITuiContentWidth` reads different state fields than `SessionPanel.Visible/.Width`, open `Private/Get-GenAITuiContentWidth.ps1` and shape the test state to produce content width 20 through the REAL function — do not mock it. Adjust the sidebar fields, not the assertion logic.

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiWordWrap.Tests.ps1 -Output Detailed"`
Expected: FAIL — the old estimate adds 1 (24 chars / width 30), so ScrollOffset is 6, not 7.

- [ ] **Step 3: Implement** — in `Private/Add-GenAITuiLine.ps1`, hoist the content-width lookup above the bump and count real rows. Replace (currently lines 36-47):

```powershell
    if ([int]$State.ScrollOffset -gt 0) {
        $w = [Math]::Max(1, [int]$State.Width)
        $visualRows = if ($Text.Length -eq 0) { 1 } else { [int][Math]::Ceiling($Text.Length / [double]$w) }
        $State.ScrollOffset = [int]$State.ScrollOffset + $visualRows
        $State.NewWhileScrolled = [int]$State.NewWhileScrolled + 1
    }

    # Wrap-cache maintenance. Decide extendability BEFORE bumping the version: the cache must currently
    # be in sync (Version == LinesVersion) and built at the same width. Otherwise the next read recomputes.
    $contentW = Get-GenAITuiContentWidth -State $State
    $cache = $State.VisCache
    $canExtend = $cache -and [int]$cache.Width -eq $contentW -and [int]$cache.Version -eq [int]$State.LinesVersion
```

with:

```powershell
    $contentW = Get-GenAITuiContentWidth -State $State

    if ([int]$State.ScrollOffset -gt 0) {
        # Count the REAL wrapped rows at the content width (word wrapping can exceed any
        # ceiling estimate, and the frame wraps at contentW, not the full frame width).
        $visualRows = @(Get-GenAITuiVisualRowsForLine -Line $line -LineIndex $newIndex -Width $contentW).Count
        if ($visualRows -lt 1) { $visualRows = 1 }
        $State.ScrollOffset = [int]$State.ScrollOffset + $visualRows
        $State.NewWhileScrolled = [int]$State.NewWhileScrolled + 1
    }

    # Wrap-cache maintenance. Decide extendability BEFORE bumping the version: the cache must currently
    # be in sync (Version == LinesVersion) and built at the same width. Otherwise the next read recomputes.
    $cache = $State.VisCache
    $canExtend = $cache -and [int]$cache.Width -eq $contentW -and [int]$cache.Version -eq [int]$State.LinesVersion
```

(Everything below — the version bump, trim, `$canExtend` extension — is untouched; `$contentW` is simply computed once, earlier.)

- [ ] **Step 4: Run tests + the existing Add-GenAITuiLine/VisCache suites, then the full suite + lint**

The new test passes; run the files found in Task 1 Step 4 again (the extend path must still agree with the fresh wrap). Then `./build.ps1 -Task Test` → 0 failed, and `./build.ps1 -Task Lint` → 0 Error-severity.

- [ ] **Step 5: CLAUDE.md** — in the TUI bullet, amend the scrollback phrase to note wrapping is at **word boundaries** (e.g. "owned 5000-line scrollback" → "owned 5000-line scrollback (word-boundary wrapped)"). One phrase, no other edits.

- [ ] **Step 6: Commit**

```bash
git add Private/Add-GenAITuiLine.ps1 tests/Private.TuiWordWrap.Tests.ps1 CLAUDE.md
git commit -m "fix(tui): scrolled-up anchor bump counts real wrapped rows at content width"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** word-boundary rule with exact semantics (Task 1) → spec SP1 ¶1; segment/selection/resize inheritance (untouched delegates) → spec SP1 ¶1; scroll-bump content-width fix (Task 2) → spec SP1 ¶2; tests incl. segment-preserving wrap + unbreakable token + scrolled-up bump → spec SP1 Testing. No gaps.

**Placeholder scan:** none — both edits carry the exact before/after code; the only conditional instruction (Task 2 Step 1 note) is a verify-the-real-function fallback, not deferred work.

**Type consistency:** the row shape `@{ LineIndex; CharStart; Length; Text; Color; Segments? }` is unchanged and asserted in Task 1's tests; Task 2 consumes `Get-GenAITuiVisualRowsForLine` with the same `-Line/-LineIndex/-Width` signature Task 1 preserves; `$line`/`$newIndex` exist at the insertion point (defined at lines 31/34 of the current file).

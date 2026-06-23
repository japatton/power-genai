# TUI Render Performance Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stop re-wrapping the whole TUI buffer on every event by caching the visual-row wrap and maintaining it incrementally, plus fold in four small render-path CPU wins — all behavior-preserving.

**Architecture:** Extract a shared per-line wrap helper so an incrementally-appended row is byte-identical to a full re-wrap by construction; add a `(LinesVersion, Width)`-keyed `VisCache` on the TUI state that the frame builder and scroll/drag reducer read, and that `Add-GenAITuiLine` extends on append/trim.

**Tech Stack:** PowerShell 7.6+ (.NET 9), Pester 5, PSScriptAnalyzer.

## Global Constraints

- PowerShell 7.6+ only. All edits are `Private/` TUI brain + tests. No new binaries; ships to IL5.
- **Do NOT touch `Private/Invoke-GenAITuiRender.ps1` or any console-write path** (the open AV-bug site).
- The cached wrap MUST be byte-identical to `@(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $w)` at all times. Any uncertainty (missing cache, width change, version skew) falls back to a full recompute.
- Cached rows are read-only (no consumer mutates them). On the cap-trim, build NEW row hashtables for kept rows (shallow copy + adjusted `LineIndex`); never mutate an existing cached row in place.
- File encoding UTF-8; do not add/strip a BOM; do not reformat unrelated lines. ASCII only in source — EXCEPT `Get-GenAIInlineSegment.ps1` already contains glyph literals in its regex; preserve those exact bytes (move, don't add or alter).
- Behavior preserved exactly; existing pure TUI suites stay green.
- Lint 0 Error-severity (`./build.ps1 -Task Lint`).
- Per-task commits: exact message per task; **no Co-Authored-By trailer**.
- Single test file run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<File>.Tests.ps1 -Output Detailed"`

## Spec reference

`docs/superpowers/specs/2026-06-23-tui-render-perf-design.md` (approved).

## File Structure

- **Modify** `Private/ConvertTo-GenAITuiVisualLine.ps1` — add `Get-GenAITuiVisualRowsForLine` (per-line helper) and `Get-GenAITuiVisualLines` (cache-aware accessor); refactor `ConvertTo-GenAITuiVisualLine` to use the helper.
- **Modify** `Private/Get-GenAITuiFrame.ps1` — read via the cache accessor.
- **Modify** `Private/Update-GenAITuiState.ps1` — `$getVis` reads via the cache accessor.
- **Modify** `Private/Invoke-GenAITuiLoop.ps1` — add `LinesVersion`/`VisCache` to the state init.
- **Modify** `Private/Add-GenAITuiLine.ps1` — bump `LinesVersion`; extend the cache on append/trim.
- **Modify** `Private/ConvertTo-GenAIStreamLine.ps1`, `Private/Get-GenAIGradientText.ps1`, `Private/Get-GenAIInlineSegment.ps1`, `Private/Format-GenAITuiHeaderPanel.ps1` — the four small items.
- **Create** `tests/Private.TuiVisCache.Tests.ps1`. **Modify** the small items' existing test files.

---

### Task 1: Extract the per-line wrap helper

**Files:**
- Modify: `Private/ConvertTo-GenAITuiVisualLine.ps1`
- Test: `tests/Private.TuiVisualLines.Tests.ps1` (run, keep green; add one helper case)

**Interfaces:**
- Produces: `Get-GenAITuiVisualRowsForLine -Line <hashtable> -LineIndex <int> -Width <int>` -> `hashtable[]` (rows `@{ LineIndex; CharStart; Length; Text; Color; Segments? }` for one logical line). `ConvertTo-GenAITuiVisualLine -Lines <list> -Width <int>` output is unchanged.

- [ ] **Step 1: Baseline — run the wrap tests**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiVisualLines.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 2: Add the per-line helper and refactor the wrap**

In `Private/ConvertTo-GenAITuiVisualLine.ps1`, replace the whole `ConvertTo-GenAITuiVisualLine` function (lines 1-63) with the helper PLUS a refactored wrap that calls it. Keep `ConvertTo-GenAITuiBufferPosition` (below it) untouched.

```powershell
function Get-GenAITuiVisualRowsForLine {
    <# .SYNOPSIS Wrap ONE logical line (@{ Text; Color; Segments? }) into its visual rows at -Width.
       .DESCRIPTION Pure. The single source of truth for wrapping one line; used by the full wrap
       (ConvertTo-GenAITuiVisualLine) and the incremental cache extension so both produce identical rows.
       .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Line, [Parameter(Mandatory = $true)][int]$LineIndex, [Parameter(Mandatory = $true)][int]$Width)
    $rows = [System.Collections.Generic.List[hashtable]]::new()
    if ($Width -lt 1) { return $rows.ToArray() }
    $text = [string]$Line.Text
    $color = [string]$Line.Color
    $segs = $Line.Segments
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
        $row = @{ LineIndex = $LineIndex; CharStart = 0; Length = 0; Text = ''; Color = $color }
        if ($segs) { $row.Segments = @() }
        $rows.Add($row)
        return $rows.ToArray()
    }
    $pos = 0
    while ($pos -lt $text.Length) {
        $len = [Math]::Min($Width, $text.Length - $pos)
        $row = @{ LineIndex = $LineIndex; CharStart = $pos; Length = $len; Text = $text.Substring($pos, $len); Color = $color }
        if ($segs) { $row.Segments = & $sliceSegs $pos $len }
        $rows.Add($row)
        $pos += $len
    }
    return $rows.ToArray()
}

function ConvertTo-GenAITuiVisualLine {
    <#
    .SYNOPSIS
        Wraps the TUI conversation buffer into width-sized visual rows (the wrap map).
    .DESCRIPTION
        Pure. Each logical line (@{ Text; Color }) becomes one or more visual rows
        @{ LineIndex; CharStart; Length; Text; Color } via hard wrapping at -Width (delegating each
        line to Get-GenAITuiVisualRowsForLine). The map is the single source of truth for BOTH rendering
        (window slicing) and mouse selection (screen cell -> buffer position), so the two can never disagree.
    .PARAMETER Lines
        The conversation buffer (list of @{ Text; Color }).
    .PARAMETER Width
        Viewport width in columns.
    .EXAMPLE
        $rows = @(ConvertTo-GenAITuiVisualLine -Lines $state.Lines -Width $state.Width)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $Lines,
        [int]$Width
    )

    $rows = [System.Collections.Generic.List[hashtable]]::new()
    if (-not $Lines -or $Width -lt 1) { return $rows.ToArray() }
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        foreach ($r in (Get-GenAITuiVisualRowsForLine -Line $Lines[$i] -LineIndex $i -Width $Width)) { $rows.Add($r) }
    }
    return $rows.ToArray()
}
```

- [ ] **Step 3: Add a direct helper test**

Append to `tests/Private.TuiVisualLines.Tests.ps1`:

```powershell
Describe 'Get-GenAITuiVisualRowsForLine' {
    It 'wraps a multi-row line with the given LineIndex' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'abcdef'; Color = 'Gray' } -LineIndex 7 -Width 4)
            $rows.Count | Should -Be 2
            $rows[0].LineIndex | Should -Be 7
            $rows[0].Text | Should -Be 'abcd'
            $rows[1].Text | Should -Be 'ef'
            $rows[1].CharStart | Should -Be 4
        }
    }
    It 'matches ConvertTo-GenAITuiVisualLine for a segmented line' {
        InModuleScope PowerGenAI {
            $line = @{ Text = 'hi there'; Color = 'text'; Segments = @(@{ Text = 'hi '; Color = 'text' }, @{ Text = 'there'; Color = 'bold' }) }
            $viaHelper = @(Get-GenAITuiVisualRowsForLine -Line $line -LineIndex 0 -Width 5)
            $viaFull = @(ConvertTo-GenAITuiVisualLine -Lines ([System.Collections.Generic.List[hashtable]]@($line)) -Width 5)
            ($viaHelper | ConvertTo-Json -Depth 6) | Should -Be ($viaFull | ConvertTo-Json -Depth 6)
        }
    }
}
```

- [ ] **Step 4: Run the wrap tests and confirm green**

Run the Step 1 command.
Expected: PASS (existing cases unchanged + the 2 new helper cases).

- [ ] **Step 5: Commit**

```bash
git add Private/ConvertTo-GenAITuiVisualLine.ps1 tests/Private.TuiVisualLines.Tests.ps1
git commit -m "refactor: extract Get-GenAITuiVisualRowsForLine (per-line wrap helper)"
```

---

### Task 2: Read-cache (Option A) + version bump

**Files:**
- Modify: `Private/ConvertTo-GenAITuiVisualLine.ps1` (add `Get-GenAITuiVisualLines`)
- Modify: `Private/Get-GenAITuiFrame.ps1` (line 64)
- Modify: `Private/Update-GenAITuiState.ps1` (line 34)
- Modify: `Private/Invoke-GenAITuiLoop.ps1` (state init, lines 24-39)
- Modify: `Private/Add-GenAITuiLine.ps1` (bump LinesVersion)
- Test: `tests/Private.TuiVisCache.Tests.ps1` (create); run `tests/Private.TuiFrame.Tests.ps1`, `tests/Private.TuiState.Tests.ps1`, `tests/Private.TuiStateShadow.Tests.ps1` (keep green)

**Interfaces:**
- Consumes: `Get-GenAITuiVisualRowsForLine` (Task 1).
- Produces: `Get-GenAITuiVisualLines -State <hashtable> -Width <int>` -> `[List[hashtable]]` (the cached wrap; callers wrap in `@(...)` as today). State gains `LinesVersion` (int) and `VisCache` (`$null` or `@{ Version; Width; Rows = [List[hashtable]] }`). `Add-GenAITuiLine` bumps `LinesVersion`.

- [ ] **Step 1: Write the cache test (read-cache + invalidation)**

Create `tests/Private.TuiVisCache.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiVisualLines read-cache' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:S = @{
                Lines = [System.Collections.Generic.List[hashtable]]@(@{ Text = 'alpha'; Color = 'Gray' }, @{ Text = 'beta'; Color = 'Gray' })
                LinesVersion = 0
                VisCache = $null
            }
        }
    }

    It 'returns the cached rows on a second call with no buffer change' {
        InModuleScope PowerGenAI {
            $a = Get-GenAITuiVisualLines -State $script:S -Width 10
            $b = Get-GenAITuiVisualLines -State $script:S -Width 10
            [System.Object]::ReferenceEquals($a, $b) | Should -BeTrue
            $script:S.VisCache.Version | Should -Be 0
            $script:S.VisCache.Width | Should -Be 10
        }
    }

    It 'recomputes when the width changes' {
        InModuleScope PowerGenAI {
            $a = Get-GenAITuiVisualLines -State $script:S -Width 10
            $b = Get-GenAITuiVisualLines -State $script:S -Width 3
            [System.Object]::ReferenceEquals($a, $b) | Should -BeFalse
            $script:S.VisCache.Width | Should -Be 3
        }
    }

    It 'recomputes after LinesVersion bumps and equals a fresh wrap' {
        InModuleScope PowerGenAI {
            [void](Get-GenAITuiVisualLines -State $script:S -Width 10)
            $script:S.Lines.Add(@{ Text = 'gamma'; Color = 'Gray' })
            $script:S.LinesVersion = 1
            $cached = @(Get-GenAITuiVisualLines -State $script:S -Width 10)
            $fresh = @(ConvertTo-GenAITuiVisualLine -Lines $script:S.Lines -Width 10)
            ($cached | ConvertTo-Json -Depth 6) | Should -Be ($fresh | ConvertTo-Json -Depth 6)
        }
    }
}

Describe 'Add-GenAITuiLine bumps LinesVersion' {
    It 'increments LinesVersion on each append' {
        InModuleScope PowerGenAI {
            $s = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); LinesVersion = 0; VisCache = $null
                    ScrollOffset = 0; Width = 20; NewWhileScrolled = 0
                    Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
                    SessionPanel = @{ Visible = $false; Width = 0 } }
            Add-GenAITuiLine -State $s -Text 'x' -Color 'Gray'
            Add-GenAITuiLine -State $s -Text 'y' -Color 'Gray'
            $s.LinesVersion | Should -Be 2
        }
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiVisCache.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAITuiVisualLines` not defined; `LinesVersion` not bumped.

- [ ] **Step 3: Add the cache accessor**

Append to `Private/ConvertTo-GenAITuiVisualLine.ps1` (after `Get-GenAITuiVisualRowsForLine`, e.g. just before `ConvertTo-GenAITuiVisualLine`, or at end of file):

```powershell
function Get-GenAITuiVisualLines {
    <# .SYNOPSIS Cache-aware buffer wrap: reuse State.VisCache when (LinesVersion, Width) match, else
       recompute the full wrap and store it. Returns a [List[hashtable]] (callers wrap in @() as today).
       .NOTES PowerShell 7.6+. Private (not exported). Memoizes onto State.VisCache; output equals a
       fresh ConvertTo-GenAITuiVisualLine. #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State, [Parameter(Mandatory = $true)][int]$Width)
    $cache = $State.VisCache
    if ($cache -and [int]$cache.Version -eq [int]$State.LinesVersion -and [int]$cache.Width -eq $Width) {
        return , $cache.Rows
    }
    $list = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($r in (ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $Width)) { $list.Add($r) }
    $State.VisCache = @{ Version = [int]$State.LinesVersion; Width = $Width; Rows = $list }
    return , $list
}
```

The unary-comma returns (`return , $list`) prevent PowerShell from unrolling the `List` so the same `List` instance comes back on a cache hit (callers still `@(...)` it to snapshot into an array, as the frame/reducer do).

- [ ] **Step 4: Wire the frame reader**

In `Private/Get-GenAITuiFrame.ps1`, replace (line 64):

```powershell
    $vis = @(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $contentW)
```

with:

```powershell
    $vis = @(Get-GenAITuiVisualLines -State $State -Width $contentW)
```

- [ ] **Step 5: Wire the reducer reader**

In `Private/Update-GenAITuiState.ps1`, replace (line 34):

```powershell
    $getVis = { @(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $W) }
```

with:

```powershell
    $getVis = { @(Get-GenAITuiVisualLines -State $State -Width $W) }
```

- [ ] **Step 6: Add the state fields**

In `Private/Invoke-GenAITuiLoop.ps1`, in the `$state = @{ ... }` init (after the `Lines = ...` line, line 25):

```powershell
        Lines = [System.Collections.Generic.List[hashtable]]::new()
```

becomes:

```powershell
        Lines = [System.Collections.Generic.List[hashtable]]::new()
        LinesVersion = 0
        VisCache = $null
```

- [ ] **Step 7: Bump LinesVersion in Add-GenAITuiLine**

In `Private/Add-GenAITuiLine.ps1`, at the very end of the function body (after the cap-trim `if` block, line 53, before the closing `}`), add:

```powershell

    $State.LinesVersion = [int]$State.LinesVersion + 1
```

- [ ] **Step 8: Run the cache test + the TUI suites**

Run:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiVisCache.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiState.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiStateShadow.Tests.ps1 -Output Detailed"`
Expected: PASS. If `Private.TuiStateShadow.Tests.ps1` fails because it enumerates the state-init keys, update its expected key set to include `LinesVersion`/`VisCache` (this test mirrors the loop's `$state` hashtable; the two new keys are a legitimate addition). If it only parses unrelated structure, it stays green untouched.

- [ ] **Step 9: Commit**

```bash
git add Private/ConvertTo-GenAITuiVisualLine.ps1 Private/Get-GenAITuiFrame.ps1 Private/Update-GenAITuiState.ps1 Private/Invoke-GenAITuiLoop.ps1 Private/Add-GenAITuiLine.ps1 tests/Private.TuiVisCache.Tests.ps1
[ -n "$(git status --porcelain tests/Private.TuiStateShadow.Tests.ps1)" ] && git add tests/Private.TuiStateShadow.Tests.ps1
git commit -m "perf: memoized TUI visual-row wrap cache (LinesVersion-keyed)"
```

---

### Task 3: Incremental append + trim (Option B)

**Files:**
- Modify: `Private/Add-GenAITuiLine.ps1`
- Test: `tests/Private.TuiVisCache.Tests.ps1` (add streaming + trim equivalence)

**Interfaces:**
- Consumes: `Get-GenAITuiVisualRowsForLine` (Task 1), `Get-GenAITuiContentWidth`, the `VisCache` shape (Task 2).
- Produces: after each `Add-GenAITuiLine`, `VisCache` (when it was in sync at the call's width) stays in sync incrementally, so the next read is a hit.

- [ ] **Step 1: Write the equivalence tests (streaming + trim)**

Append to `tests/Private.TuiVisCache.Tests.ps1`:

```powershell
Describe 'Add-GenAITuiLine incremental wrap cache' {
    function New-VisState {
        @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); LinesVersion = 0; VisCache = $null
           ScrollOffset = 0; Width = 12; NewWhileScrolled = 0
           Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
           SessionPanel = @{ Visible = $false; Width = 0 } }
    }

    It 'keeps the cache equal to a fresh wrap after each streamed line' {
        InModuleScope PowerGenAI {
            $s = & (Get-Command New-VisState -CommandType Function)
            $w = Get-GenAITuiContentWidth -State $s
            foreach ($t in @('short', 'a much longer line that wraps', '', 'pipe | cell', 'tail')) {
                [void](Get-GenAITuiVisualLines -State $s -Width $w)   # prime/read
                Add-GenAITuiLine -State $s -Text $t -Color 'Gray'
                $cached = @((Get-GenAITuiVisualLines -State $s -Width $w).ToArray())
                $fresh = @(ConvertTo-GenAITuiVisualLine -Lines $s.Lines -Width $w)
                ($cached | ConvertTo-Json -Depth 6) | Should -Be ($fresh | ConvertTo-Json -Depth 6)
            }
        }
    }

    It 'keeps the cache equal to a fresh wrap across the 5000-line cap trim' {
        InModuleScope PowerGenAI {
            $s = & (Get-Command New-VisState -CommandType Function)
            $w = Get-GenAITuiContentWidth -State $s
            for ($i = 0; $i -lt 5003; $i++) {
                [void](Get-GenAITuiVisualLines -State $s -Width $w)
                Add-GenAITuiLine -State $s -Text ("line-$i-xxxxxxxxxxxxxxxx") -Color 'Gray'
            }
            $s.Lines.Count | Should -Be 5000
            $cached = @((Get-GenAITuiVisualLines -State $s -Width $w).ToArray())
            $fresh = @(ConvertTo-GenAITuiVisualLine -Lines $s.Lines -Width $w)
            ($cached | ConvertTo-Json -Depth 6) | Should -Be ($fresh | ConvertTo-Json -Depth 6)
            $cached[0].LineIndex | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run it and confirm the trim case fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiVisCache.Tests.ps1 -Output Detailed"`
Expected: the streaming case may already pass (Task 2 recomputes on every read, which is correct), but the assertions are the regression guard. After Step 3 both stay green; the value is proving incremental extension stays identical. (If both already pass via recompute, that is fine — Step 3 makes them pass via the incremental path, which the next step verifies did not break equivalence.)

- [ ] **Step 3: Add the incremental extend to Add-GenAITuiLine**

Replace the entire body of `Add-GenAITuiLine` (everything after the `param(...)` block) so it captures cache-extendability before the version bump, records the new line's index, and extends `VisCache` on append/trim. The full new body:

```powershell
    $cap = 5000
    $line = @{ Text = $Text; Color = $Color }
    if ($Segments) { $line.Segments = @($Segments) }
    $State.Lines.Add($line)
    $newIndex = $State.Lines.Count - 1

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
    $State.LinesVersion = [int]$State.LinesVersion + 1

    $trim = 0
    if ($State.Lines.Count -gt $cap) {
        $trim = $State.Lines.Count - $cap
        $State.Lines.RemoveRange(0, $trim)
        if ($State.Selection.Active) {
            $State.Selection.Anchor.Line = [int]$State.Selection.Anchor.Line - $trim
            $State.Selection.Focus.Line = [int]$State.Selection.Focus.Line - $trim
            if ($State.Selection.Anchor.Line -lt 0 -or $State.Selection.Focus.Line -lt 0) {
                $State.Selection.Active = $false
                $State.Selection.Dragging = $false
            }
        }
    }

    if ($canExtend) {
        $rows = $cache.Rows
        foreach ($r in (Get-GenAITuiVisualRowsForLine -Line $line -LineIndex $newIndex -Width $contentW)) { $rows.Add($r) }
        if ($trim -gt 0) {
            # Mirror RemoveRange(0,$trim): drop trimmed lines' rows and shift the rest down. Build NEW
            # row hashtables for kept rows so previously-returned snapshots are never mutated.
            $kept = [System.Collections.Generic.List[hashtable]]::new()
            foreach ($r in $rows) {
                if ([int]$r.LineIndex -lt $trim) { continue }
                $copy = @{} + $r
                $copy.LineIndex = [int]$r.LineIndex - $trim
                $kept.Add($copy)
            }
            $rows = $kept
        }
        $State.VisCache = @{ Version = [int]$State.LinesVersion; Width = $contentW; Rows = $rows }
    }
```

(`@{} + $r` produces a shallow copy of the row hashtable; `Segments` is carried by reference and is never mutated.)

- [ ] **Step 4: Run the cache tests + the buffer suites**

Run:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiVisCache.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"`
Expected: PASS — streaming and trim equivalence green (the incremental path matches a fresh wrap), the LinesVersion-bump and read-cache cases still green, frame tests unchanged.

- [ ] **Step 5: Commit**

```bash
git add Private/Add-GenAITuiLine.ps1 tests/Private.TuiVisCache.Tests.ps1
git commit -m "perf: extend the TUI wrap cache incrementally on append and trim"
```

---

### Task 4: `ConvertTo-GenAIStreamLine` per-chunk guard

**Files:**
- Modify: `Private/ConvertTo-GenAIStreamLine.ps1`
- Test (run, keep green; add a case): `tests/Private.ConvertToGenAIStreamLine.Tests.ps1`

**Interfaces:** none (internal; same outputs).

- [ ] **Step 1: Baseline + add a no-newline case**

Append to `tests/Private.ConvertToGenAIStreamLine.Tests.ps1`:

```powershell
Describe 'ConvertTo-GenAIStreamLine no-newline chunk' {
    It 'emits nothing and buffers a chunk with no newline' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text 'partial line no newline'
            @($r.Lines).Count | Should -Be 0
            $r.State.Buf | Should -Be 'partial line no newline'
        }
    }
    It 'emits the completed line once a newline arrives' {
        InModuleScope PowerGenAI {
            $r1 = ConvertTo-GenAIStreamLine -State $null -Text 'hello'
            $r2 = ConvertTo-GenAIStreamLine -State $r1.State -Text " world`n"
            @($r2.Lines).Count | Should -Be 1
            $r2.Lines[0].Text | Should -Be 'hello world'
        }
    }
}
```

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ConvertToGenAIStreamLine.Tests.ps1 -Output Detailed"`
Expected: PASS (the new cases pass on current code too — they lock behavior the guard must preserve).

- [ ] **Step 2: Guard the per-chunk work**

In `Private/ConvertTo-GenAIStreamLine.ps1`, replace the block from line 33 (the `$width = ...` line) through line 91 (the end of the `if ($Flush) { ... }` block) — i.e. the `$width`/`$ascii` setup, the three scriptblocks, the `while` loop, and the `if ($Flush)` block — by wrapping it all in a single guard. Concretely, replace:

```powershell
    $width = if ($script:genAITuiState -and $script:genAITuiState.Width) { [Math]::Max(20, [int]$script:genAITuiState.Width) } else { 80 }
    $ascii = -not (Test-GenAIColorSupported)
    $lines = [System.Collections.Generic.List[hashtable]]::new()
```

with:

```powershell
    $lines = [System.Collections.Generic.List[hashtable]]::new()
    if ($buf.Contains("`n") -or $Flush) {
    $width = if ($script:genAITuiState -and $script:genAITuiState.Width) { [Math]::Max(20, [int]$script:genAITuiState.Width) } else { 80 }
    $ascii = -not (Test-GenAIColorSupported)
```

and then add a single closing `}` immediately AFTER the existing `if ($Flush) { ... }` block (after line 91's `}`), before the `return` on line 93. Do not change any code inside; only the `$lines = ...` line moved up and the guard `if`/closing `}` were added around the rest. (Re-indentation of the wrapped block is optional; if you re-indent, change indentation only — no logic edits.)

- [ ] **Step 3: Run the suite and confirm green**

Run the Step 1 command.
Expected: PASS, same counts. (Behavior is identical: the wrapped logic only ever produced output when a newline or `-Flush` was present.)

- [ ] **Step 4: Commit**

```bash
git add Private/ConvertTo-GenAIStreamLine.ps1 tests/Private.ConvertToGenAIStreamLine.Tests.ps1
git commit -m "perf: skip per-chunk stream-line work when no newline and no flush"
```

---

### Task 5: `Get-GenAIGradientText` static memo

**Files:**
- Modify: `Private/Get-GenAIGradientText.ps1`
- Test (run, keep green; add a case): `tests/Private.GradientText.Tests.ps1`

**Interfaces:** none (internal; same outputs).

- [ ] **Step 1: Add a memoization test**

Append to `tests/Private.GradientText.Tests.ps1`:

```powershell
Describe 'Get-GenAIGradientText static memoization' {
    It 'returns identical output for the static path and caches it' {
        InModuleScope PowerGenAI {
            $a = Get-GenAIGradientText -Text 'PowerGenAI'
            $b = Get-GenAIGradientText -Text 'PowerGenAI'
            $a | Should -Be $b
            $script:genAIGradientCache.ContainsKey('PowerGenAI|59,194,212|212,59,180') | Should -BeTrue
        }
    }
    It 'does not cache the animated (Phase >= 0) path' {
        InModuleScope PowerGenAI {
            $p0 = Get-GenAIGradientText -Text 'Hdr' -Phase 0.1
            $p1 = Get-GenAIGradientText -Text 'Hdr' -Phase 0.9
            $p0 | Should -Not -Be $p1
        }
    }
}
```

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GradientText.Tests.ps1 -Output Detailed"`
Expected: the "static memoization" case FAILS (`$script:genAIGradientCache` does not exist yet); other cases pass.

- [ ] **Step 2: Add the static-path memo**

In `Private/Get-GenAIGradientText.ps1`, after the `param(...)` block (after line 31) insert:

```powershell

    if ($Phase -lt 0) {
        if ($null -eq $script:genAIGradientCache) { $script:genAIGradientCache = @{} }
        $cacheKey = $Text + '|' + ($From -join ',') + '|' + ($To -join ',')
        if ($script:genAIGradientCache.ContainsKey($cacheKey)) { return $script:genAIGradientCache[$cacheKey] }
    }
```

Then change the final `return $sb.ToString()` (line 48) to:

```powershell
    $result = $sb.ToString()
    if ($Phase -lt 0) { $script:genAIGradientCache[$cacheKey] = $result }
    return $result
```

- [ ] **Step 3: Run the suite and confirm green**

Run the Step 1 command.
Expected: PASS (memoization case now green; animated path still varies).

- [ ] **Step 4: Commit**

```bash
git add Private/Get-GenAIGradientText.ps1 tests/Private.GradientText.Tests.ps1
git commit -m "perf: memoize the static gradient-text result"
```

---

### Task 6: `Get-GenAIInlineSegment` compiled-regex hoist

**Files:**
- Modify: `Private/Get-GenAIInlineSegment.ps1`
- Test (run, keep green): `tests/Private.InlineSegment.Tests.ps1`

**Interfaces:** none (internal; same outputs).

- [ ] **Step 1: Baseline — run the colorizer suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.InlineSegment.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 2: Hoist the compiled regex**

In `Private/Get-GenAIInlineSegment.ps1`, at the TOP of the file (before `function Get-GenAIInlineSegment {`), add a module-load compiled regex built from the EXACT current pattern (preserve the glyph bytes verbatim — do not retype the glyphs, copy them from line 30):

```powershell
$script:genAIInlineSegmentRx = [regex]::new('(`[^`]+`)|(\*\*[^*]+\*\*)|([✅✔✖❌⚠]️?)', [System.Text.RegularExpressions.RegexOptions]::Compiled)

```

Then inside the function, remove the per-call pattern (line 30):

```powershell
    $pattern = '(`[^`]+`)|(\*\*[^*]+\*\*)|([✅✔✖❌⚠]️?)'
```

and change the match loop (line 33) from:

```powershell
    foreach ($m in [regex]::Matches($Line, $pattern)) {
```

to:

```powershell
    foreach ($m in $script:genAIInlineSegmentRx.Matches($Line)) {
```

- [ ] **Step 3: Run the suite and confirm green**

Run the Step 1 command.
Expected: PASS, same counts. (Same pattern, same matches; `[regex]::Matches($s,$p)` and `$rx.Matches($s)` are equivalent for this case-sensitive symbolic pattern.)

- [ ] **Step 4: Commit**

```bash
git add Private/Get-GenAIInlineSegment.ps1
git commit -m "perf: hoist the inline-segment regex to a cached compiled instance"
```

---

### Task 7: `Format-GenAITuiHeaderPanel` StringBuilder

**Files:**
- Modify: `Private/Format-GenAITuiHeaderPanel.ps1`
- Test (run, keep green): `tests/Private.HeaderPanel.Tests.ps1`

**Interfaces:** none (internal; same outputs).

- [ ] **Step 1: Baseline — run the header-panel suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HeaderPanel.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 2: Replace the `$render` pipeline with a StringBuilder**

In `Private/Format-GenAITuiHeaderPanel.ps1`, replace (line 50):

```powershell
    $render = { param($segs) ($segs | ForEach-Object { if ($null -ne $_.Raw) { [string]$_.Raw } else { & $wrap $_.R $_.T } }) -join '' }
```

with:

```powershell
    $render = { param($segs)
        $sb = [System.Text.StringBuilder]::new()
        foreach ($seg in @($segs)) {
            if ($null -ne $seg.Raw) { [void]$sb.Append([string]$seg.Raw) } else { [void]$sb.Append((& $wrap $seg.R $seg.T)) }
        }
        $sb.ToString()
    }
```

- [ ] **Step 3: Run the suite and confirm green**

Run the Step 1 command.
Expected: PASS, same counts. (`foreach` + `Append` with no separator == `ForEach-Object` + `-join ''`, same order.)

- [ ] **Step 4: Run the FULL suite + lint (branch-wide verification)**

Run: `./build.ps1 -Task Test`
Expected: 0 failures (baseline + the new `Private.TuiVisCache` cases + the added small-item cases).

Run: `./build.ps1 -Task Lint`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable; note that `Get-GenAIInlineSegment.ps1`'s glyph literals are pre-existing, not newly introduced).

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAITuiHeaderPanel.ps1
git commit -m "perf: build the TUI header panel rows with a StringBuilder"
```

---

## Self-Review

**1. Spec coverage:**
- Per-line wrap helper (linchpin) → Task 1. ✅
- Read-cache (Option A) + LinesVersion + state fields + wired readers → Task 2. ✅
- Incremental append + trim (Option B), new rows for kept lines on trim → Task 3. ✅
- Stream-line chunk guard → Task 4. ✅
- Gradient static memo → Task 5. ✅
- Inline-segment compiled-regex hoist (glyphs preserved; `Get-GenAILineColor` left native) → Task 6. ✅
- Header-panel StringBuilder → Task 7. ✅
- Equivalence tests (per-line, read-cache, streaming, trim, width-change) + existing suites + full suite + lint → Tasks 1-3, 7. ✅
- `Invoke-GenAITuiRender` untouched → no task edits it. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Every code step has exact before/after or full bodies; every test step has runnable code. ✅

**3. Type/name consistency:** `Get-GenAITuiVisualRowsForLine -Line/-LineIndex/-Width` (Task 1) consumed identically in Tasks 2-3. `Get-GenAITuiVisualLines -State/-Width` (Task 2) wired in frame + reducer the same way; returns a `[List[hashtable]]` consistently. `VisCache = @{ Version; Width; Rows }` with `Rows` a `List` — produced in Task 2's accessor and extended in Task 3 via `$rows.Add`. `LinesVersion` bumped in Add-GenAITuiLine (Task 2) and read for extendability (Task 3). `$script:genAIGradientCache` / `$script:genAIInlineSegmentRx` named identically in code + tests. ✅

## Execution Handoff

Plan complete and saved to `docs/superpowers/plans/2026-06-23-tui-render-perf.md`. Two execution options:

1. **Subagent-Driven (recommended)** — fresh subagent per task, review between tasks.
2. **Inline Execution** — execute in this session with checkpoints.

Which approach?

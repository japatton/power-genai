# Header Battery Readout Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show a live, color-coded combined battery percentage in the TUI header.

**Architecture:** A pure formatter (`Format-GenAIBattery`) turns percent/charging/present into header text + a level role; the frame renders that as a colored trailing span on the `h2` line; a thin `Get-GenAIBatteryStatus` probe reads Windows' combined `SystemInformation.PowerStatus` and `Update-GenAITuiHeader` refreshes the header fields on a 30s throttle.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer, System.Windows.Forms (in-box on Windows).

## Global Constraints

- **PowerShell 7.6+ only.** New helpers in `Private/`.
- **Pure helpers take values and return values; no I/O in them.** `Format-GenAIBattery` is pure (no `Get-Date`, no probe). The probe and the throttle are the only impure pieces.
- **Tests never hit the network/host/console.** Pester 5, `InModuleScope PowerGenAI`. `Get-GenAIBatteryStatus` is mocked wherever it would otherwise run.
- **Combined figure from Windows:** `[System.Windows.Forms.SystemInformation]::PowerStatus.BatteryLifePercent` (taskbar number, weighted across all batteries). Never per-instance math.
- **Color by level (reuse existing roles):** `notice-error` (red) <20%, `notice-warn` (amber) 20–39%, `glyph-ok` (green) ≥40%. `⚡ ` prefix when charging.
- **Charging glyph in source as `[char]0x26A1`** (no literal emoji in `.ps1` files, to avoid encoding churn).
- **Regression-safe:** a header state without `BatteryText` renders byte-identically to today.
- **30-second throttle** on the probe (cached in `$script:genAIBatteryProbe`).
- **Degrades to nothing** when no battery / assembly unavailable (`Present=$false` → empty text).
- **Lint:** `Invoke-ScriptAnalyzer -Path ./<file> -Settings ./PSScriptAnalyzerSettings.psd1` → 0 Errors.
- **One commit per task**, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
  `git add` impl + test files; verify `git show --stat HEAD` lists them.
- Run one test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`

## File Structure

- `Private/Format-GenAIBattery.ps1` (create) — pure: percent/charging/present → `@{ Text; Role }`.
- `Private/Get-GenAIBatteryStatus.ps1` (create) — thin probe over `SystemInformation.PowerStatus`; CI-untested.
- `Private/Get-GenAITuiFrame.ps1` (modify) — render the battery span on `h2`.
- `Private/Update-GenAITuiHeader.ps1` (modify) — throttled probe → `Header.BatteryText`/`BatteryRole`.
- `Private/Invoke-GenAITuiLoop.ps1` (modify) — init `BatteryText=''`/`BatteryRole=''` in `$state.Header`.
- Tests: `tests/Private.Battery.Tests.ps1` (new); additions to `tests/Private.TuiFrame.Tests.ps1`, `tests/Private.TuiHeader.Tests.ps1`.

---

### Task 1: `Format-GenAIBattery` (pure formatter)

**Files:**
- Create: `Private/Format-GenAIBattery.ps1`
- Test: `tests/Private.Battery.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Format-GenAIBattery -Percent <int> -Charging <bool> -Present <bool> -> @{ Text = <string>; Role = <string> }`. Not present → `@{ Text=''; Role='' }`. Else `Text` = (`⚡ ` if charging) + `"<p>%"` (p clamped 0..100); `Role` = `notice-error` (<20) / `notice-warn` (<40) / `glyph-ok` (else). `⚡` is `[char]0x26A1`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.Battery.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAIBattery' {
    It 'renders a charging healthy battery green with a bolt prefix' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 87 -Charging $true -Present $true
            $r.Text | Should -Be ([char]0x26A1 + ' 87%')
            $r.Role | Should -Be 'glyph-ok'
        }
    }
    It 'renders a low battery amber with no prefix when on battery' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 23 -Charging $false -Present $true
            $r.Text | Should -Be '23%'
            $r.Role | Should -Be 'notice-warn'
        }
    }
    It 'renders a critical battery red' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 8 -Charging $false -Present $true
            $r.Text | Should -Be '8%'
            $r.Role | Should -Be 'notice-error'
        }
    }
    It 'keeps the level color red even while charging when critical' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 8 -Charging $true -Present $true
            $r.Text | Should -Be ([char]0x26A1 + ' 8%')
            $r.Role | Should -Be 'notice-error'
        }
    }
    It 'returns empty text and role when no battery is present' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 0 -Charging $false -Present $false
            $r.Text | Should -Be ''
            $r.Role | Should -Be ''
        }
    }
    It 'clamps out-of-range percentages' {
        InModuleScope PowerGenAI {
            (Format-GenAIBattery -Percent 150 -Charging $false -Present $true).Text | Should -Be '100%'
            (Format-GenAIBattery -Percent -5 -Charging $false -Present $true).Text | Should -Be '0%'
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** ("term 'Format-GenAIBattery' is not recognized").

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Battery.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Implement**

```powershell
# Private/Format-GenAIBattery.ps1
function Format-GenAIBattery {
    <#
    .SYNOPSIS
        Formats a battery reading into header display text + a level color role.
    .DESCRIPTION
        Pure. Returns @{ Text; Role }. When -Present is $false, both are empty (nothing renders).
        Otherwise Text is the percentage (clamped 0..100) prefixed with a lightning bolt when
        -Charging, and Role is a semantic color role by charge level: 'notice-error' (red) below 20%,
        'notice-warn' (amber) below 40%, else 'glyph-ok' (green). The level color is independent of
        charging (a charging-but-critical battery still reads red). The bolt is [char]0x26A1.
    .PARAMETER Percent
        Battery charge 0-100 (clamped).
    .PARAMETER Charging
        Whether the system is on AC / charging (adds the bolt prefix).
    .PARAMETER Present
        Whether a battery exists; $false yields empty text+role.
    .EXAMPLE
        Format-GenAIBattery -Percent 87 -Charging $true -Present $true   # -> @{ Text='⚡ 87%'; Role='glyph-ok' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [int]$Percent = 0,
        [bool]$Charging = $false,
        [bool]$Present = $false
    )

    if (-not $Present) { return @{ Text = ''; Role = '' } }
    $p = [Math]::Max(0, [Math]::Min(100, [int]$Percent))
    $role = if ($p -lt 20) { 'notice-error' } elseif ($p -lt 40) { 'notice-warn' } else { 'glyph-ok' }
    $prefix = if ($Charging) { [string][char]0x26A1 + ' ' } else { '' }
    return @{ Text = ($prefix + $p + '%'); Role = $role }
}
```

- [ ] **Step 4: Run → PASS** (6 tests). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAIBattery.ps1 tests/Private.Battery.Tests.ps1
git commit -m "feat: pure battery formatter (level color + charging bolt)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 2: Render the battery span in `Get-GenAITuiFrame`

**Files:**
- Modify: `Private/Get-GenAITuiFrame.ps1`
- Test: `tests/Private.TuiFrame.Tests.ps1` (APPEND a `Describe` block)

**Interfaces:**
- Consumes: `$State.Header.BatteryText` (string) and `$State.Header.BatteryRole` (color role), plus the existing `$colorMap`.
- Produces: the `h2` header line, unchanged when `BatteryText` is empty/absent; when set, the model/turns text stays `header-meta` and a trailing `   <BatteryText>` span is colored with `BatteryRole`. The battery is dropped (model info kept) when it doesn't fit `hdrW`.

- [ ] **Step 1: Write the failing test** (APPEND to `tests/Private.TuiFrame.Tests.ps1`)

```powershell
Describe 'Get-GenAITuiFrame battery span' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:bf = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 80; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = '87%'; BatteryRole = 'glyph-ok' }
                ColorMap = @{ 'header-title' = '96'; 'header-meta' = '90'; 'glyph-ok' = '92'; 'separator' = '90'; 'Gray' = '37'; 'status' = '90'; 'input' = '37' }
            }
        }
    }
    It 'renders the battery text in the header row' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:bf
            ($f.Rows[1] -replace ([char]27 + '\[[0-9;]*m'), '') | Should -Match '87%'
        }
    }
    It 'colors the battery span with its level role' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:bf
            $e = [char]27
            $f.Rows[1] | Should -Match ([regex]::Escape("$e[92m") + '87%')
        }
    }
    It 'keeps Height rows and full Width when the battery is shown' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:bf
            $f.Rows.Count | Should -Be 10
            $e = [char]27
            ($f.Rows[1] -replace "$e\[[0-9;]*m", '').Length | Should -Be 80
        }
    }
    It 'drops the battery (keeps the model) when the header is too narrow' {
        InModuleScope PowerGenAI {
            $script:bf.Width = 30
            $f = Get-GenAITuiFrame -State $script:bf
            $plain = $f.Rows[1] -replace ([char]27 + '\[[0-9;]*m'), ''
            $plain | Should -Match 'Model'
            $plain | Should -Not -Match '87%'
        }
    }
    It 'is byte-identical in the header row whether BatteryText is empty or absent' {
        InModuleScope PowerGenAI {
            $script:bf.Header.BatteryText = ''
            $a = Get-GenAITuiFrame -State $script:bf
            $script:bf.Header.Remove('BatteryText'); $script:bf.Header.Remove('BatteryRole')
            $b = Get-GenAITuiFrame -State $script:bf
            $a.Rows[1] | Should -Be $b.Rows[1]
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** (battery text not rendered).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiFrame.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Replace the `h2` build.** In `Private/Get-GenAITuiFrame.ps1`, find these two lines:

```powershell
    $h2 = & $padHdr ("  Model: " + $hdr.Model + "   STREAM " + $streamTxt + "   JSON " + $jsonTxt + "   turns " + $hdr.Turns + $tok + $last)
    $rows.Add((& $colorRow $h2 'header-meta'))
```
Replace them with:
```powershell
    $h2meta = "  Model: " + $hdr.Model + "   STREAM " + $streamTxt + "   JSON " + $jsonTxt + "   turns " + $hdr.Turns + $tok + $last
    $battText = [string]$hdr.BatteryText
    if ([string]::IsNullOrEmpty($battText) -or (($h2meta.Length + 3 + $battText.Length) -gt $hdrW)) {
        # No battery, or it won't fit: render exactly as before (model info wins; truncate/pad to hdrW).
        $rows.Add((& $colorRow (& $padHdr $h2meta) 'header-meta'))
    } else {
        # Battery fits: meta stays header-meta, the trailing battery span takes its level role.
        $battRole = [string]$hdr.BatteryRole
        $visible = ($h2meta + '   ' + $battText).PadRight($hdrW)
        $cut = $h2meta.Length + 3
        $metaPart = $visible.Substring(0, $cut)
        $battPart = $visible.Substring($cut, $battText.Length)
        $tailPart = $visible.Substring($cut + $battText.Length)
        $metaCode = $colorMap['header-meta']; if (-not $metaCode) { $metaCode = 37 }
        $battCode = $colorMap[$battRole]; if (-not $battCode) { $battCode = $metaCode }
        $rows.Add((' ' * $logoCols) + "$e[" + $metaCode + 'm' + $metaPart + "$e[0m" + "$e[" + $battCode + 'm' + $battPart + "$e[0m" + "$e[" + $metaCode + 'm' + $tailPart + "$e[0m")
    }
```

(Notes: `$padHdr`, `$colorRow`, `$colorMap`, `$hdrW`, `$logoCols`, and `$e` are all already defined above this point in the function. The no-battery branch passes the SAME string the old code passed to `padHdr`, so its output is byte-identical. `$battText.Length` counts the bolt as one unit; if the glyph renders double-width only trailing padding is affected, never the model info.)

- [ ] **Step 4: Run → PASS** (existing TuiFrame tests + the new block, incl. the byte-identical regression). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiFrame.ps1 tests/Private.TuiFrame.Tests.ps1
git commit -m "feat: render the battery span in the TUI header line

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 3: Battery probe + throttled header refresh + loop init

**Files:**
- Create: `Private/Get-GenAIBatteryStatus.ps1`
- Modify: `Private/Update-GenAITuiHeader.ps1`, `Private/Invoke-GenAITuiLoop.ps1`
- Test: `tests/Private.TuiHeader.Tests.ps1` (add a mock to the existing tests + append a battery `Describe`)

**Interfaces:**
- Consumes: `Format-GenAIBattery` (Task 1).
- Produces:
  - `Get-GenAIBatteryStatus -> @{ Present; Percent; Charging }` — reads `SystemInformation.PowerStatus`; `Present=$false` on no-battery / failure. Thin, CI-untested.
  - `Update-GenAITuiHeader` additionally sets `$State.Header.BatteryText` / `BatteryRole`, re-probing at most every 30s via `$script:genAIBatteryProbe = @{ At=[datetime]; Status=@{...} }`.
  - `Invoke-GenAITuiLoop` initial `$state.Header` includes `BatteryText=''`/`BatteryRole=''`.

- [ ] **Step 1: Add the battery tests AND make the existing header tests deterministic.**

In `tests/Private.TuiHeader.Tests.ps1`, add this `Mock` as the FIRST line inside the `InModuleScope PowerGenAI { ... }` body of EACH of the three existing `It` blocks (so the throttle's probe is stubbed and never touches the host):

```powershell
            Mock Get-GenAIBatteryStatus { @{ Present = $false; Percent = 0; Charging = $false } }
```

Then APPEND this new `Describe` to the same file:

```powershell
Describe 'Update-GenAITuiHeader battery' {
    It 'sets battery header fields from the probe' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIBatteryProbe = $null
            Mock Get-GenAIBatteryStatus { @{ Present = $true; Percent = 87; Charging = $true } }
            $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = '' } }
            Update-GenAITuiHeader -State $st
            $st.Header.BatteryText | Should -Be ([char]0x26A1 + ' 87%')
            $st.Header.BatteryRole | Should -Be 'glyph-ok'
        }
    }
    It 'throttles the probe to one call within the 30s window' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIBatteryProbe = $null
            Mock Get-GenAIBatteryStatus { @{ Present = $true; Percent = 50; Charging = $false } }
            $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = '' } }
            Update-GenAITuiHeader -State $st
            Update-GenAITuiHeader -State $st
            Should -Invoke Get-GenAIBatteryStatus -Times 1 -Exactly
        }
    }
    It 're-probes after the cache ages past 30s' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIBatteryProbe = @{ At = (Get-Date).AddSeconds(-60); Status = @{ Present = $true; Percent = 50; Charging = $false } }
            Mock Get-GenAIBatteryStatus { @{ Present = $true; Percent = 90; Charging = $true } }
            $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = '' } }
            Update-GenAITuiHeader -State $st
            Should -Invoke Get-GenAIBatteryStatus -Times 1 -Exactly
            $st.Header.BatteryText | Should -Be ([char]0x26A1 + ' 90%')
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** (the new battery `Describe` fails: `Get-GenAIBatteryStatus` undefined and `Update-GenAITuiHeader` doesn't set the fields).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiHeader.Tests.ps1 -Output Detailed"`

- [ ] **Step 3a: Create the probe.**

```powershell
# Private/Get-GenAIBatteryStatus.ps1
function Get-GenAIBatteryStatus {
    <#
    .SYNOPSIS
        Reads the system's combined battery status from Windows.
    .DESCRIPTION
        Returns @{ Present; Percent; Charging }. Uses [System.Windows.Forms.SystemInformation]::PowerStatus,
        which reports the SAME combined, capacity-weighted figure Windows shows in the taskbar - so a
        machine with two batteries (e.g. a Surface Book 2 tablet + base) is aggregated by the OS, not by
        per-instance math. Percent = round(BatteryLifePercent * 100) clamped 0..100; Charging =
        PowerLineStatus is Online. No battery (NoSystemBattery) or any failure (assembly unavailable on
        non-Windows / Server Core) yields Present=$false; never throws.

        Intentionally NOT unit-tested: it only reads a .NET static (not cleanly mockable), like
        Invoke-LatencyTest. All display logic lives in the pure Format-GenAIBattery.
    .EXAMPLE
        $b = Get-GenAIBatteryStatus
    .NOTES
        PowerShell 7.6+. Private (not exported). Windows-only; degrades to Present=$false elsewhere.
    #>
    [CmdletBinding()]
    param()
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
        if ($ps.BatteryChargeStatus.HasFlag([System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery)) {
            return @{ Present = $false; Percent = 0; Charging = $false }
        }
        $pct = [int][Math]::Round([double]$ps.BatteryLifePercent * 100)
        $pct = [Math]::Max(0, [Math]::Min(100, $pct))
        $charging = ($ps.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Online)
        return @{ Present = $true; Percent = $pct; Charging = $charging }
    } catch {
        return @{ Present = $false; Percent = 0; Charging = $false }
    }
}
```

- [ ] **Step 3b: Add the throttled refresh to `Update-GenAITuiHeader`.** At the END of the function body (after the `$State.Header.Turns = ...` line, before the closing brace), add:

```powershell
    # Battery: re-probe at most every 30s (the probe is comparatively slow); reuse the cache otherwise.
    $now = Get-Date
    if (-not $script:genAIBatteryProbe -or -not $script:genAIBatteryProbe.At -or (($now - $script:genAIBatteryProbe.At).TotalSeconds -ge 30)) {
        $script:genAIBatteryProbe = @{ At = $now; Status = (Get-GenAIBatteryStatus) }
    }
    $s = $script:genAIBatteryProbe.Status
    $batt = Format-GenAIBattery -Percent ([int]$s.Percent) -Charging ([bool]$s.Charging) -Present ([bool]$s.Present)
    $State.Header.BatteryText = [string]$batt.Text
    $State.Header.BatteryRole = [string]$batt.Role
```

- [ ] **Step 3c: Init the header fields in the loop.** In `Private/Invoke-GenAITuiLoop.ps1`, the `$state` literal's `Header = @{ ... }` line currently ends with `...; LastTurnSeconds = $null }`. Add the two fields:

```powershell
        Header = @{ Version = '2.0.0'; Model = $Model; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = '' }
```

- [ ] **Step 4: Run → PASS.**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiHeader.Tests.ps1 -Output Detailed"` → PASS (existing 3 + new 3).
Module loads: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed (report the count).
Lint each modified/created file → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAIBatteryStatus.ps1 Private/Update-GenAITuiHeader.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Private.TuiHeader.Tests.ps1
git commit -m "feat: live combined battery in the TUI header (throttled probe)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

## Self-Review

**1. Spec coverage:**
- Live header readout → Tasks 2 (render) + 3 (refresh). ✅
- Combined Windows figure (`PowerStatus.BatteryLifePercent`, multi-battery) → Task 3 probe. ✅
- Color by level (glyph-ok/notice-warn/notice-error) + charging bolt → Task 1. ✅
- 30s throttle → Task 3 (`$script:genAIBatteryProbe`). ✅
- Dropped first on narrow widths; byte-identical when absent → Task 2 (+ regression test). ✅
- Degrades to nothing (no battery / no assembly) → Task 3 probe (`Present=$false`) → Task 1 empty. ✅
- Probe intentionally CI-untested; pure logic tested → Tasks 1 & 3. ✅
- Deploy boundary (Private only; local read-only) → respected. ✅

**2. Placeholder scan:** No TBD/vague steps; every code step is complete. ✅

**3. Type consistency:** `@{ Present; Percent; Charging }` is produced by `Get-GenAIBatteryStatus` and consumed by `Update-GenAITuiHeader` (reads `.Percent/.Charging/.Present`) → `Format-GenAIBattery -Percent -Charging -Present` → `@{ Text; Role }` → `Header.BatteryText`/`BatteryRole` → read by `Get-GenAITuiFrame`. Names/keys identical across all four. The `$script:genAIBatteryProbe = @{ At; Status }` shape is written and read consistently in Task 3 and its tests. Roles (`glyph-ok`/`notice-warn`/`notice-error`) match between Task 1 and the Task 2 test's ColorMap. ✅

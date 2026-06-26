# Graceful TUI Degradation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On the known-broken pwsh 7.6.x / outdated-ConPTY hosts, run a no-alt-screen "Safe" TUI by default (Classic line mode as the floor) instead of crashing — with environment overrides.

**Architecture:** A pure mode resolver picks Full / Safe / Classic; `Start-GenAIChat` routes on it and stores it on `$script:genAITuiMode`; a pure screen-control helper supplies the VT enter/exit string so `Enter-GenAITui` omits the alternate-screen toggle in Safe mode. The frame renderer is unchanged.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- PowerShell 7.6+ only. All edits are `Public/`/`Private/` PowerShell + tests; no binaries, no native changes.
- Do NOT touch the frame renderer (`Invoke-GenAITuiRender.ps1`) or the native input interop.
- VT escape strings are built with `[char]27` (ASCII source); do not embed raw ESC bytes. UTF-8, no BOM churn, no unrelated reformatting. ASCII-only source.
- Mode values are the exact strings `'Full'`, `'Safe'`, `'Classic'`.
- Decision order (first match wins): NOCOLOR/redirected/no-RawUI/native-fail → `Classic`; `POWERGENAI_FORCE_TUI` truthy → `Full`; pwsh 7.6.x → `Safe`; else → `Full`. The hard `Classic` conditions beat `FORCE_TUI`.
- Safe mode = NO alternate screen: enter emits `ESC[2J ESC[H ESC[?25l`; exit emits `ESC[0m ESC[?25h`. Full mode is today's `ESC[?1049h ESC[?25l` / `ESC[0m ESC[?25h ESC[?1049l`.
- Classic line mode is a PERMANENT supported fallback (the `feature/remove-classic-ui` branch is abandoned — do not merge it).
- Tests never hit the network, the real host, or a real console: pure functions + mocks only.
- Lint must stay at 0 Error-severity findings (`./build.ps1 -Task Lint`).
- Per-task commits: exact message per task; no Co-Authored-By trailer.
- Single test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<File>.Tests.ps1 -Output Detailed"`

## Spec reference

`docs/superpowers/specs/2026-06-25-graceful-tui-degradation-design.md` (approved).

## File Structure

- **Modify** `Public/Start-GenAIChat.ps1` — add `Resolve-GenAITuiMode` (pure) + `Get-GenAITuiMode` (gather); convert `Test-GenAITuiSupported` to a shim; route on the mode.
- **Modify** `Private/Enter-GenAITui.ps1` — add `Get-GenAITuiScreenControl` (pure); use it in `Enter-GenAITui`/`Exit-GenAITui`/`Invoke-GenAITuiModal`.
- **Create** `tests/Private.TuiMode.Tests.ps1`, `tests/Private.TuiScreenControl.Tests.ps1`, `tests/Private.TuiNoCursorGet.Tests.ps1`.
- **Modify** `tests/Public.StartGenAIChat.Tests.ps1` — re-point the TUI-supported mocks to the mode resolver.

---

### Task 1: Mode resolver

**Files:**
- Modify: `Public/Start-GenAIChat.ps1` (add `Resolve-GenAITuiMode` + `Get-GenAITuiMode`; rewrite `Test-GenAITuiSupported` body, lines 250-275)
- Test: `tests/Private.TuiMode.Tests.ps1` (create)

**Interfaces:**
- Produces: `Resolve-GenAITuiMode -NoColor <bool> -Redirected <bool> -HasRawUI <bool> -NativeOk <bool> -ForceTui <bool> -PSVersion <version>` → `'Full'|'Safe'|'Classic'` (pure). `Get-GenAITuiMode` → same set (gathers real inputs). `Test-GenAITuiSupported` → `[bool]` (`$true` unless mode is `Classic`).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.TuiMode.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Resolve-GenAITuiMode' {
    $base = @{ NoColor = $false; Redirected = $false; HasRawUI = $true; NativeOk = $true; ForceTui = $false; PSVersion = [version]'7.6.0' }

    It 'returns Classic when NOCOLOR is set' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NoColor $true) | Should -Be 'Classic' }
    }
    It 'returns Classic when output is redirected' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -Redirected $true) | Should -Be 'Classic' }
    }
    It 'returns Classic when RawUI is absent' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -HasRawUI $false) | Should -Be 'Classic' }
    }
    It 'returns Classic when the native type fails to compile' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NativeOk $false) | Should -Be 'Classic' }
    }
    It 'returns Safe on pwsh 7.6.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a) | Should -Be 'Safe' }
    }
    It 'returns Full on pwsh 7.5.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -PSVersion ([version]'7.5.0')) | Should -Be 'Full' }
    }
    It 'returns Full on pwsh 7.7.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -PSVersion ([version]'7.7.0')) | Should -Be 'Full' }
    }
    It 'FORCE_TUI returns Full even on 7.6.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -ForceTui $true) | Should -Be 'Full' }
    }
    It 'hard Classic conditions beat FORCE_TUI' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -ForceTui $true -Redirected $true) | Should -Be 'Classic' }
    }
}

Describe 'Test-GenAITuiSupported shim' {
    It 'is false exactly when the mode is Classic' {
        InModuleScope PowerGenAI {
            Mock Get-GenAITuiMode { 'Classic' }; Test-GenAITuiSupported | Should -BeFalse
            Mock Get-GenAITuiMode { 'Safe' };    Test-GenAITuiSupported | Should -BeTrue
            Mock Get-GenAITuiMode { 'Full' };    Test-GenAITuiSupported | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiMode.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Resolve-GenAITuiMode` / `Get-GenAITuiMode` not defined.

- [ ] **Step 3: Add the resolver + gather, and convert the shim**

In `Public/Start-GenAIChat.ps1`, replace the whole `Test-GenAITuiSupported` function (lines 250-275) with the three functions below:

```powershell
function Resolve-GenAITuiMode {
    <#
    .SYNOPSIS
        Pure decision: the interactive UI mode ('Full' | 'Safe' | 'Classic') from explicit inputs.
    .DESCRIPTION
        Hard Classic conditions (no color / redirected / no RawUI / native type unavailable) win first;
        then POWERGENAI_FORCE_TUI -> Full; then pwsh 7.6.x -> Safe (no alt-screen, to dodge the known
        ConPTY-skew TUI crash); else Full. Pure: same inputs -> same output.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [bool]$NoColor, [bool]$Redirected, [bool]$HasRawUI, [bool]$NativeOk, [bool]$ForceTui,
        [version]$PSVersion
    )
    if ($NoColor -or $Redirected -or -not $HasRawUI -or -not $NativeOk) { return 'Classic' }
    if ($ForceTui) { return 'Full' }
    if ($PSVersion.Major -eq 7 -and $PSVersion.Minor -eq 6) { return 'Safe' }
    return 'Full'
}

function Get-GenAITuiMode {
    <#
    .SYNOPSIS
        Resolves the interactive UI mode ('Full' | 'Safe' | 'Classic') for this host.
    .DESCRIPTION
        Gathers the real host inputs (redirection, RawUI, native compile, env, pwsh version) and defers
        to Resolve-GenAITuiMode. Order matters: redirected/non-interactive hosts short-circuit BEFORE the
        native layer is touched. On 7.6.x defaults to Safe (no alt-screen); POWERGENAI_FORCE_TUI forces
        Full; POWERGENAI_NOCOLOR forces Classic.
    .NOTES
        PowerShell 7.6+. Lives in Start-GenAIChat.ps1 (REPL-owned policy helper). The gather is
        CI-untested (real console); the decision (Resolve-GenAITuiMode) is pure and unit-tested.
    #>
    [CmdletBinding()]
    param()
    try {
        $redirected = ([Console]::IsOutputRedirected -or [Console]::IsInputRedirected)
        $hasRawUI = [bool]($Host -and $Host.UI -and $Host.UI.RawUI)
        $nativeOk = if ($redirected -or -not $hasRawUI) { $false } else { [bool](Initialize-GenAITuiType) }
        return (Resolve-GenAITuiMode `
            -NoColor ([bool]$env:POWERGENAI_NOCOLOR) `
            -Redirected $redirected `
            -HasRawUI $hasRawUI `
            -NativeOk $nativeOk `
            -ForceTui (Test-GenAITruthy -Value $env:POWERGENAI_FORCE_TUI) `
            -PSVersion $PSVersionTable.PSVersion)
    } catch {
        Write-Verbose "TUI mode probe failed: $_"
        return 'Classic'
    }
}

function Test-GenAITuiSupported {
    <#
    .SYNOPSIS
        Reports whether ANY full-screen TUI mode can run on this host (i.e. the mode is not Classic).
    .EXAMPLE
        if (Test-GenAITuiSupported) { '<tui>' } else { '<classic>' }
    .NOTES
        PowerShell 7.6+. Thin shim over Get-GenAITuiMode (kept for callers that want the yes/no answer).
    #>
    [CmdletBinding()]
    param()
    return ((Get-GenAITuiMode) -ne 'Classic')
}
```

(The `$nativeOk` guard preserves the original ordering note: the native type is only probed when not redirected and RawUI is present.)

- [ ] **Step 4: Run the test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiMode.Tests.ps1 -Output Detailed"`
Expected: PASS (all `Resolve-GenAITuiMode` cases + the shim cases).

- [ ] **Step 5: Commit**

```bash
git add Public/Start-GenAIChat.ps1 tests/Private.TuiMode.Tests.ps1
git commit -m "feat: Get-GenAITuiMode resolver (Full/Safe/Classic) + Test-GenAITuiSupported shim"
```

---

### Task 2: Safe-mode screen control (no alt-screen)

**Files:**
- Modify: `Private/Enter-GenAITui.ps1` (add `Get-GenAITuiScreenControl`; use it at lines 22, 45, 73, 80)
- Test: `tests/Private.TuiScreenControl.Tests.ps1` (create)

**Interfaces:**
- Produces: `Get-GenAITuiScreenControl -Action 'Enter'|'Exit' -Safe <bool>` → the VT control string. Consumes `$script:genAITuiMode` (default `Full` when unset).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.TuiScreenControl.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiScreenControl' {
    It 'Full enter uses the alternate screen' {
        InModuleScope PowerGenAI {
            $s = Get-GenAITuiScreenControl -Action 'Enter' -Safe $false
            $s | Should -BeLike "*[?1049h*"
            $s | Should -BeLike "*[?25l*"
        }
    }
    It 'Full exit pops the alternate screen' {
        InModuleScope PowerGenAI {
            (Get-GenAITuiScreenControl -Action 'Exit' -Safe $false) | Should -BeLike "*[?1049l*"
        }
    }
    It 'Safe enter clears the main buffer and never touches the alternate screen' {
        InModuleScope PowerGenAI {
            $s = Get-GenAITuiScreenControl -Action 'Enter' -Safe $true
            $s | Should -BeLike "*[2J*"
            $s | Should -BeLike "*[H*"
            $s | Should -BeLike "*[?25l*"
            $s | Should -Not -BeLike "*1049*"
        }
    }
    It 'Safe exit shows the cursor and never touches the alternate screen' {
        InModuleScope PowerGenAI {
            $s = Get-GenAITuiScreenControl -Action 'Exit' -Safe $true
            $s | Should -BeLike "*[?25h*"
            $s | Should -Not -BeLike "*1049*"
        }
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiScreenControl.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAITuiScreenControl` not defined.

- [ ] **Step 3: Add the pure helper**

At the TOP of `Private/Enter-GenAITui.ps1` (before `function Enter-GenAITui {`), add:

```powershell
function Get-GenAITuiScreenControl {
    <#
    .SYNOPSIS
        The VT control string for entering/leaving the TUI screen, by mode.
    .DESCRIPTION
        Pure. Full mode toggles the alternate screen buffer (ESC[?1049h / ESC[?1049l). Safe mode never
        touches the alternate buffer (it is the documented trigger of the pwsh 7.6/.NET 10 ConPTY-skew
        crash): enter clears the main buffer (ESC[2J ESC[H), exit just restores color + cursor. Cursor
        hide/show and the SGR reset are emitted in both modes.
    .PARAMETER Action
        'Enter' or 'Exit'.
    .PARAMETER Safe
        $true for the no-alt-screen mode.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][ValidateSet('Enter', 'Exit')][string]$Action, [bool]$Safe)
    $e = [char]27
    if ($Action -eq 'Enter') {
        if ($Safe) { return "$e[2J$e[H$e[?25l" } else { return "$e[?1049h$e[?25l" }
    }
    if ($Safe) { return "$e[0m$e[?25h" } else { return "$e[0m$e[?25h$e[?1049l" }
}
```

- [ ] **Step 4: Wire the four console writes to the helper**

In `Private/Enter-GenAITui.ps1`, replace line 22:

```powershell
        [Console]::Write("$e[?1049h$e[?25l")
```

with:

```powershell
        [Console]::Write((Get-GenAITuiScreenControl -Action 'Enter' -Safe ($script:genAITuiMode -eq 'Safe')))
```

Replace line 45:

```powershell
        try { [Console]::Write("$e[0m$e[?25h$e[?1049l") } catch { Write-Verbose 'alt-screen exit write failed' }
```

with:

```powershell
        try { [Console]::Write((Get-GenAITuiScreenControl -Action 'Exit' -Safe ($script:genAITuiMode -eq 'Safe'))) } catch { Write-Verbose 'alt-screen exit write failed' }
```

Replace line 73:

```powershell
    [Console]::Write("$e[0m$e[?25h$e[?1049l")
```

with:

```powershell
    [Console]::Write((Get-GenAITuiScreenControl -Action 'Exit' -Safe ($script:genAITuiMode -eq 'Safe')))
```

Replace line 80:

```powershell
        [Console]::Write("$e[?1049h$e[?25l")
```

with:

```powershell
        [Console]::Write((Get-GenAITuiScreenControl -Action 'Enter' -Safe ($script:genAITuiMode -eq 'Safe')))
```

(The `$e = [char]27` lines in those functions are now unused by these calls but are still used by other writes in the same functions — leave them.)

- [ ] **Step 5: Run the test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiScreenControl.Tests.ps1 -Output Detailed"`
Expected: PASS (4/4).

- [ ] **Step 6: Commit**

```bash
git add Private/Enter-GenAITui.ps1 tests/Private.TuiScreenControl.Tests.ps1
git commit -m "feat: Safe (no-alt-screen) TUI screen control gated by mode"
```

---

### Task 3: Route Start-GenAIChat on the mode + regression guard

**Files:**
- Modify: `Public/Start-GenAIChat.ps1` (lines 66-70, 110, 133-139)
- Modify: `tests/Public.StartGenAIChat.Tests.ps1` (re-point the TUI-supported mocks)
- Test: `tests/Private.TuiNoCursorGet.Tests.ps1` (create)

**Interfaces:**
- Consumes: `Get-GenAITuiMode` (Task 1), `$script:genAITuiMode` read by `Enter-GenAITui` (Task 2).
- Produces: `Start-GenAIChat` sets `$script:genAITuiMode` to the resolved mode before `Invoke-GenAITuiLoop` and routes Classic vs TUI on it.

- [ ] **Step 1: Add the no-cursor-GET regression test (locks the Safe-mode invariant)**

Create `tests/Private.TuiNoCursorGet.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'TUI render/lifecycle path performs no cursor-position GET' {
    # Safe mode relies on the TUI never invalidating-then-querying the cursor. The render path positions
    # the cursor with absolute VT (ESC[r;cH, a SET) and tracks CursorCol internally; reading the cursor
    # ($Host.UI.RawUI.CursorPosition / [Console]::GetCursorPosition) or emitting a DSR query (ESC[6n)
    # would re-introduce the crash trigger. ([Console]::WindowWidth/Height are allowed - they read the
    # buffer size on a valid handle and are not the alt-screen-invalidation trigger.)
    It 'never reads CursorPosition or queries the cursor in the TUI source' {
        $dir = Join-Path $PSScriptRoot '..\Private'
        foreach ($name in 'Invoke-GenAITuiRender.ps1', 'Get-GenAITuiFrame.ps1', 'Invoke-GenAITuiLoop.ps1', 'Enter-GenAITui.ps1') {
            $src = Get-Content -LiteralPath (Join-Path $dir $name) -Raw
            $src | Should -Not -Match 'RawUI\.CursorPosition'
            $src | Should -Not -Match '\[Console\]::(GetCursorPosition|CursorTop|CursorLeft)'
            $src | Should -Not -Match '\[6n'   # DSR cursor-position report query
        }
    }
}
```

- [ ] **Step 2: Run it and confirm it passes (it locks current behavior)**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiNoCursorGet.Tests.ps1 -Output Detailed"`
Expected: PASS (the TUI path already has no cursor GET; this guards it).

- [ ] **Step 3: Route Start-GenAIChat on the mode**

In `Public/Start-GenAIChat.ps1`, replace lines 66-70:

```powershell
    $useTui = -not $Classic
    if ($useTui -and -not (Test-GenAITuiSupported)) {
        Write-Host "• TUI unavailable on this host - using classic mode." -ForegroundColor DarkGray
        $useTui = $false
    }
```

with:

```powershell
    $tuiMode = if ($Classic) { 'Classic' } else { Get-GenAITuiMode }
    if (-not $Classic -and $tuiMode -eq 'Classic') {
        Write-Host "• TUI unavailable on this host - using classic mode." -ForegroundColor DarkGray
    }
```

Replace line 110:

```powershell
    $showPicker = ($useTui -and [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
```

with:

```powershell
    $showPicker = ($tuiMode -ne 'Classic' -and [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
```

Replace lines 133-139:

```powershell
    if ($useTui) {
        $finished = Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens $MaxHistoryTokens
        if ($finished) { Save-GenAIActiveSession; Write-Host "`nEnding session. Goodbye!`n" -ForegroundColor DarkGray; return }
        # $false = user chose /classic (or TUI failed late): fall through to the classic loop with the
        # same live session state already initialized above.
        Write-Host "• Classic mode (deprecated; will be removed in a future version)." -ForegroundColor DarkGray
    }
```

with:

```powershell
    if ($tuiMode -ne 'Classic') {
        $script:genAITuiMode = $tuiMode
        $finished = Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens $MaxHistoryTokens
        if ($finished) { Save-GenAIActiveSession; Write-Host "`nEnding session. Goodbye!`n" -ForegroundColor DarkGray; return }
        # $false = user chose /classic (or TUI failed late): fall through to the classic loop with the
        # same live session state already initialized above.
        Write-Host "• Switching to classic line mode." -ForegroundColor DarkGray
    }
```

- [ ] **Step 4: Re-point the Start-GenAIChat tests to the mode resolver**

In `tests/Public.StartGenAIChat.Tests.ps1`, the session-activation tests mock the old gate. Replace (use `replace_all`):
- every `Mock Test-GenAITuiSupported { $true }` → `Mock Get-GenAITuiMode { 'Full' }`
- every `Mock Test-GenAITuiSupported { $false }` → `Mock Get-GenAITuiMode { 'Classic' }`

The `-Classic`-driven dispatcher/streaming tests are unaffected (they pass `-Classic`, which forces `'Classic'` before `Get-GenAITuiMode` is consulted).

- [ ] **Step 5: Run the affected suites**

Run:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiNoCursorGet.Tests.ps1 -Output Detailed"`
Expected: PASS. (The session-activation tests now drive routing via `Get-GenAITuiMode`; the `-Classic` tests still force classic.)

- [ ] **Step 6: Full suite + lint**

Run: `./build.ps1 -Task Test`
Expected: 0 failures (baseline + the 3 new test files' cases).

Run: `./build.ps1 -Task Lint`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable).

- [ ] **Step 7: Commit**

```bash
git add Public/Start-GenAIChat.ps1 tests/Public.StartGenAIChat.Tests.ps1 tests/Private.TuiNoCursorGet.Tests.ps1
git commit -m "feat: route Start-GenAIChat on the TUI mode; guard no-cursor-GET in the TUI path"
```

---

## Self-Review

**1. Spec coverage:**
- Three-mode resolver with the exact decision order + hard-Classic-beats-FORCE_TUI → Task 1 (`Resolve-GenAITuiMode`). ✅
- `Get-GenAITuiMode` gather + `Test-GenAITuiSupported` shim → Task 1. ✅
- Safe mode = no alt-screen (enter `ESC[2J ESC[H`, exit no `?1049l`), gating the 4 writes → Task 2. ✅
- `Start-GenAIChat` routes on the mode, sets `$script:genAITuiMode`, picker on non-Classic → Task 3. ✅
- No-cursor-GET regression guard → Task 3. ✅
- Env overrides (NOCOLOR→Classic, FORCE_TUI→Full) → Task 1 resolver + tests. ✅
- Classic retained (abandon classic-removal) → reflected by keeping `-Classic`/classic loop + the message fix; the branch abandonment is a repo decision, not a code task. ✅
- Manifest floor: explicitly out of scope (spec non-goal). ✅
- Tests for resolver, screen control, no-cursor-GET, routing + full suite + lint → Tasks 1-3. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Every code step shows exact before/after or full bodies; every test step is runnable. ✅

**3. Type/name consistency:** Mode strings `'Full'`/`'Safe'`/`'Classic'` used identically across tasks. `Resolve-GenAITuiMode` params (`-NoColor/-Redirected/-HasRawUI/-NativeOk/-ForceTui/-PSVersion`) consumed identically by `Get-GenAITuiMode` and the tests. `Get-GenAITuiScreenControl -Action/-Safe` produced in Task 2, called identically at all 4 sites. `$script:genAITuiMode` set in Task 3, read in Task 2's wiring. `Get-GenAITuiMode` mocked in the Task 3 test edits matches the Task 1 function name. ✅

## Execution Handoff

Plan complete and saved to `docs/superpowers/plans/2026-06-25-graceful-tui-degradation.md`. Two execution options:

1. **Subagent-Driven (recommended)** — fresh subagent per task, review between tasks.
2. **Inline Execution** — execute in this session with checkpoints.

Which approach?

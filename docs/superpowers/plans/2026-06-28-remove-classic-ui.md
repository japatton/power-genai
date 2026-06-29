# Remove the Classic Line-Mode UI (TUI-only) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the TUI (Full + Safe) the sole interactive UI; remove the classic line-mode REPL entirely, with headless (`-Prompt`) as the documented fallback for hosts that can't run a TUI.

**Architecture:** Keep the pure mode resolver but relabel its floor `Classic → Unsupported`. `Start-GenAIChat` short-circuits `Unsupported` hosts to a guidance notice (`Show-GenAITuiUnavailableNotice`) pointing at headless, otherwise runs the TUI loop. Delete the classic reader/continuation/`while`-loop, the `-Classic` switch, and the `/classic` command.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+** only; modern syntax (`??`, `?.`, ternary) is fine.
- **ASCII-only** source; **UTF-8 without BOM** (do not add or churn BOMs).
- **Resolver shape `Full` / `Safe` / `Unsupported`**, exact decision order: `if ($NoColor -or $Redirected -or -not $HasRawUI -or -not $NativeOk) { 'Unsupported' }`; `if ($ForceTui) { 'Full' }`; `if (7.6.x) { 'Safe' }`; else `'Full'`.
- **`POWERGENAI_NOCOLOR` → Unsupported** (escape hatch to headless), **`POWERGENAI_FORCE_TUI` → Full**.
- **Hard-remove** the `-Classic` switch and `/classic` command (breaking change — parameter-binding error if `-Classic` is passed).
- **Keep** `Step-GenAILineEditor` (the TUI input row shares it) and the headless `-Prompt`/`-OutputFormat` path.
- Tests: **never hit network/host/real-console**; mock at `Invoke-GenAIRestCall` / `Invoke-GenAIStreamCall` / `Invoke-GenAITuiLoop`. Full Pester suite + lint must end at **0 Error-severity**.
- Each task ends with a commit; subagent task commits carry **no** Co-Authored-By trailer.

## File Structure

- `Public/Start-GenAIChat.ps1` — entry point + the `Resolve-GenAITuiMode` / `Get-GenAITuiMode` / `Test-GenAITuiSupported` helpers + slash-command registrations. (Tasks 1, 3)
- `Private/Show-GenAITuiUnavailableNotice.ps1` — **new** guidance helper. (Task 2)
- `Private/Invoke-GenAITuiLoop.ps1` — TUI loop; drop `/classic` handling + classic-referencing text. (Task 4)
- `Private/Read-GenAILine.ps1`, `Private/Resolve-GenAILineContinuation.ps1` — **deleted**. (Task 5)
- Tests: `Private.TuiMode.Tests.ps1` (Task 1), `Private.TuiUnavailableNotice.Tests.ps1` **new** (Task 2), `Public.StartGenAIChat.Tests.ps1` (Task 3), deletions `Private.ResolveGenAILineContinuation.Tests.ps1` + `Private.SessionDispatch.Tests.ps1` (Task 5).
- Docs: `CLAUDE.md`, `README.md`, `docs/claude-code-parity.md`, `docs/slash-autocomplete-design.md` (Task 6).

**Coverage note:** the `-Classic`-driven `Start-GenAIChat` tests (streaming, buffered fallback, history-poisoning, `!` routing) duplicate behavior already unit-tested in `tests/Private.InvokeGenAIChatTurn.Tests.ps1` (`streams a reply…`, `falls back to buffered…`, `returns null and does not poison history…`, `respects streaming-disabled…`). Deleting them loses no real coverage.

---

### Task 1: Relabel the resolver floor `Classic → Unsupported`

**Files:**
- Modify: `Public/Start-GenAIChat.ps1` (`Resolve-GenAITuiMode` ~250-270, `Get-GenAITuiMode` catch ~300, `Test-GenAITuiSupported` ~315)
- Test: `tests/Private.TuiMode.Tests.ps1`

**Interfaces:**
- Produces: `Resolve-GenAITuiMode` returns `'Full' | 'Safe' | 'Unsupported'`; `Get-GenAITuiMode` returns the same (catch → `'Unsupported'`); `Test-GenAITuiSupported` = `(Get-GenAITuiMode) -ne 'Unsupported'`.

- [ ] **Step 1: Update the tests to expect `Unsupported`**

In `tests/Private.TuiMode.Tests.ps1`, in the `Describe 'Resolve-GenAITuiMode'` block, change the four hard-condition cases and titles from `Classic` to `Unsupported`:

```powershell
    It 'returns Unsupported when NOCOLOR is set' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NoColor $true) | Should -Be 'Unsupported' }
    }
    It 'returns Unsupported when output is redirected' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -Redirected $true) | Should -Be 'Unsupported' }
    }
    It 'returns Unsupported when RawUI is absent' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -HasRawUI $false) | Should -Be 'Unsupported' }
    }
    It 'returns Unsupported when the native type fails to compile' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NativeOk $false) | Should -Be 'Unsupported' }
    }
```

And the `hard … beat FORCE_TUI` case:

```powershell
    It 'hard Unsupported conditions beat FORCE_TUI' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -ForceTui $true -Redirected $true) | Should -Be 'Unsupported' }
    }
```

In `Describe 'Test-GenAITuiSupported shim'`, change the shim test:

```powershell
    It 'is false exactly when the mode is Unsupported' {
        InModuleScope PowerGenAI {
            Mock Get-GenAITuiMode { 'Unsupported' }; Test-GenAITuiSupported | Should -BeFalse
            Mock Get-GenAITuiMode { 'Safe' };        Test-GenAITuiSupported | Should -BeTrue
            Mock Get-GenAITuiMode { 'Full' };        Test-GenAITuiSupported | Should -BeTrue
        }
    }
```

(The `Safe on 7.6.x` / `Full on 7.5.x` / `Full on 7.7.x` / `FORCE_TUI returns Full` cases are unchanged.)

- [ ] **Step 2: Run the tests; confirm they FAIL**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiMode.Tests.ps1 -Output Detailed"`
Expected: FAIL — the resolver still returns `Classic`.

- [ ] **Step 3: Relabel the resolver, gather catch, and shim**

In `Public/Start-GenAIChat.ps1`:

`Resolve-GenAITuiMode` — change the hard-condition return:
```powershell
    if ($NoColor -or $Redirected -or -not $HasRawUI -or -not $NativeOk) { return 'Unsupported' }
```
`Get-GenAITuiMode` — change the catch:
```powershell
    } catch {
        Write-Verbose "TUI mode probe failed: $_"
        return 'Unsupported'
    }
```
`Test-GenAITuiSupported` — change the shim:
```powershell
    return ((Get-GenAITuiMode) -ne 'Unsupported')
```

Also update the comment-based help text in those three functions: replace `'Classic'` with `'Unsupported'` in the `.SYNOPSIS`/`.DESCRIPTION` lines (`Resolve-GenAITuiMode` `.SYNOPSIS` "('Full' | 'Safe' | 'Unsupported')" and `.DESCRIPTION` "Hard Unsupported conditions … win first"; `Get-GenAITuiMode` `.SYNOPSIS` "('Full' | 'Safe' | 'Unsupported')" and `.DESCRIPTION` "POWERGENAI_NOCOLOR forces Unsupported."; `Test-GenAITuiSupported` `.SYNOPSIS` "(i.e. the mode is not Unsupported)").

- [ ] **Step 4: Run the tests; confirm they PASS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiMode.Tests.ps1 -Output Detailed"`
Expected: PASS (10/10).

- [ ] **Step 5: Commit**

```bash
git add Public/Start-GenAIChat.ps1 tests/Private.TuiMode.Tests.ps1
git commit -m "refactor: relabel TUI resolver floor Classic -> Unsupported"
```

---

### Task 2: Add the `Show-GenAITuiUnavailableNotice` guidance helper

**Files:**
- Create: `Private/Show-GenAITuiUnavailableNotice.ps1`
- Test: `tests/Private.TuiUnavailableNotice.Tests.ps1` (create)

**Interfaces:**
- Produces: `Show-GenAITuiUnavailableNotice` (no params; writes guidance via `Write-Host`; returns nothing).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.TuiUnavailableNotice.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Show-GenAITuiUnavailableNotice' {
    It 'prints guidance that names the console requirement and the -Prompt escape hatch' {
        InModuleScope PowerGenAI {
            $script:emitted = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:emitted.Add([string]$Object) }
            Show-GenAITuiUnavailableNotice
            $all = ($script:emitted -join "`n")
            $all | Should -Match '-Prompt'
            $all | Should -Match 'POWERGENAI_NOCOLOR'
        }
    }
    It 'returns nothing' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            (Show-GenAITuiUnavailableNotice) | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run it; confirm it FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiUnavailableNotice.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Show-GenAITuiUnavailableNotice` not defined.

- [ ] **Step 3: Create the helper**

Create `Private/Show-GenAITuiUnavailableNotice.ps1` (ASCII, no BOM):

```powershell
function Show-GenAITuiUnavailableNotice {
    <#
    .SYNOPSIS
        Prints the guidance shown when the interactive TUI cannot run on this host.
    .DESCRIPTION
        Shown when Get-GenAITuiMode resolves to 'Unsupported' (no RawUI, redirected I/O, native-compile
        failure, or POWERGENAI_NOCOLOR set) or the TUI fails to start. Points at a VT-capable host and the
        headless -Prompt escape hatch. Writes to the host; returns nothing.
    .EXAMPLE
        Show-GenAITuiUnavailableNotice
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    Write-Host ""
    Write-Host "PowerGenAI's interactive UI needs a real console with VT support." -ForegroundColor Yellow
    Write-Host "  - Run it in Windows Terminal or conhost (not a redirected/piped host, ISE, or a CI runner)." -ForegroundColor Gray
    Write-Host "  - POWERGENAI_NOCOLOR disables the interactive UI - unset it to run interactively." -ForegroundColor Gray
    Write-Host '  - For scripted or one-shot use:  Start-GenAIChat -Prompt "<text>" [-OutputFormat text|markdown|json]' -ForegroundColor Gray
    Write-Host ""
}
```

- [ ] **Step 4: Run it; confirm it PASSES**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiUnavailableNotice.Tests.ps1 -Output Detailed"`
Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add Private/Show-GenAITuiUnavailableNotice.ps1 tests/Private.TuiUnavailableNotice.Tests.ps1
git commit -m "feat: add Show-GenAITuiUnavailableNotice guidance helper"
```

---

### Task 3: Make `Start-GenAIChat` TUI-only

**Files:**
- Modify: `Public/Start-GenAIChat.ps1` (param ~27, `.SYNOPSIS` ~6-7, mode block ~66-69, comments ~76-79, picker gate ~109, loop block ~132-139, classic `while` loop ~141-247, `/classic` registration ~330-332)
- Test: `tests/Public.StartGenAIChat.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAITuiMode` (Task 1, returns `Full`/`Safe`/`Unsupported`); `Show-GenAITuiUnavailableNotice` (Task 2); `Invoke-GenAITuiLoop` (returns `$true` on normal exit, `$false` on a late TUI failure).
- Produces: `Start-GenAIChat` no longer has a `-Classic` parameter; on `Unsupported` it shows the notice and returns without activating a session or looping.

- [ ] **Step 1: Rewrite the affected tests**

In `tests/Public.StartGenAIChat.Tests.ps1`:

1. **Delete** the entire `Describe 'Start-GenAIChat dispatcher routing'` block's first four `It`s that pass `-Classic` (`routes a ! prefix…`, `sends plain text…`, `does not poison history…`, `runs an Action slash command (/models)…`) and the whole `Describe 'Start-GenAIChat streaming'` block (both `It`s pass `-Classic`). Their behavior is covered by `tests/Private.InvokeGenAIChatTurn.Tests.ps1`.

2. **Replace** the `It 'auto-falls back to classic with a notice when the TUI cannot start'` with:

```powershell
    It 'shows the unavailable notice and does not loop when the mode is Unsupported' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Get-GenAITuiMode { 'Unsupported' }
            Mock Show-GenAITuiUnavailableNotice { }
            Mock Invoke-GenAITuiLoop { $true }

            Start-GenAIChat -Stream:$false -PersistHistory:$false

            Should -Invoke Show-GenAITuiUnavailableNotice -Times 1 -Exactly
            Should -Invoke Invoke-GenAITuiLoop -Times 0 -Exactly
        }
    }
```

3. **Replace** the `It 'registers /classic and /copy commands'` with:

```powershell
    It 'no longer registers /classic; still registers /copy' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('classic') | Should -BeFalse
            $script:GenAISlashCommands.ContainsKey('copy') | Should -BeTrue
        }
    }
```

(Keep the `It '/copy puts the last assistant reply on the clipboard'` test as-is.)

4. In `Describe 'Start-GenAIChat session activation'`, **replace** `It 'persists the active session conversation on a normal classic exit'` with a TUI-exit version that drives persistence through a mocked loop:

```powershell
    It 'persists the active session conversation on a normal TUI exit' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Get-GenAITuiMode { 'Full' }
            Mock Invoke-GenAITuiLoop {
                $script:genAIChatHistory = @(
                    @{ role = 'user'; content = 'hello there' },
                    @{ role = 'assistant'; content = 'hi back' }
                )
                return $true
            }

            Start-GenAIChat -Stream:$false -PersistHistory:$false | Out-Null

            $script:genAIActiveSession | Should -Not -BeNullOrEmpty
            $saved = Import-GenAISession -Name $script:genAIActiveSession.Name
            @($saved.Messages).Count | Should -Be 2
            $saved.Messages[0].role | Should -Be 'user'
            $saved.Messages[1].role | Should -Be 'assistant'
        }
    }
```

(The `creates and activates a default session`, `activates the most-recently-used session`, and the `Start-GenAIChat TUI session-state initialization` tests already mock `Get-GenAITuiMode { 'Full' }` + `Invoke-GenAITuiLoop` and stay unchanged.)

- [ ] **Step 2: Run the suite; confirm it FAILS**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Show-GenAITuiUnavailableNotice` not yet wired into `Start-GenAIChat`; `/classic` still registered.

- [ ] **Step 3: Remove the `-Classic` param and update the synopsis**

In `Public/Start-GenAIChat.ps1`, delete the `[switch]$Classic,` line from `param(...)`. In the `.SYNOPSIS`/`.DESCRIPTION`, change the line that reads "read a line (with Tab-completion via Read-GenAILine), dispatch slash commands…" to describe the TUI, e.g.:

```
        The main entry point. Renders the banner, then runs the full-screen TUI (Full or Safe mode):
        an event-driven loop that dispatches slash commands (/help, /models, /buildfeature, …), runs
        native PowerShell via the '!' prefix, or sends input to the AI. Hosts that can't run a TUI get
        a guidance notice and exit; use headless (-Prompt) for scripted/one-shot runs.
```

- [ ] **Step 4: Replace the mode block (was lines 66-69)**

Replace:
```powershell
    $tuiMode = if ($Classic) { 'Classic' } else { Get-GenAITuiMode }
    if (-not $Classic -and $tuiMode -eq 'Classic') {
        Write-Host "• TUI unavailable on this host - using classic mode." -ForegroundColor DarkGray
    }
```
with:
```powershell
    $tuiMode = Get-GenAITuiMode
    if ($tuiMode -eq 'Unsupported') { Show-GenAITuiUnavailableNotice; return }
```

- [ ] **Step 5: Update the session-state comment and the picker gate**

The comment block above the session-state init (the "Falling through TUI -> /classic" comment, ~76-79) should read:
```powershell
    # Session state - initialized BEFORE the TUI loop so the TUI (which reads genAIInputHistory /
    # genAIHistoryFile and runs turns against genAIActiveModel / genAIStreamEnabled) starts from one
    # consistent initialization.
```
Change the picker gate (was line 109) — `Unsupported` has already returned, so drop the mode clause:
```powershell
    $showPicker = ([string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
```

- [ ] **Step 6: Replace the loop block and delete the classic `while` loop**

Replace the block (was lines 132-139):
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
**and the entire classic `while ($true) { … }` loop that follows it (through the trailing `Save-GenAIActiveSession` at the end of the function)** with:
```powershell
    $script:genAITuiMode = $tuiMode
    $finished = Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens $MaxHistoryTokens
    if ($finished) {
        Save-GenAIActiveSession
        Write-Host "`nEnding session. Goodbye!`n" -ForegroundColor DarkGray
        return
    }
    # $false = the TUI failed to start/run; persist what we have and show the headless guidance.
    Save-GenAIActiveSession
    Show-GenAITuiUnavailableNotice
}
```
After this edit, the `Start-GenAIChat` function body ends at that closing brace; everything from the old `while ($true)` through the old final `Save-GenAIActiveSession` is gone.

- [ ] **Step 7: Remove the `/classic` command registration**

Delete the whole block (was lines 330-332):
```powershell
Register-GenAISlashCommand -Name 'classic' -Description 'Drop to the classic line-mode REPL (deprecated; TUI sessions only)' -Type 'Action' -Action {
    Write-Host "`n• Classic mode is deprecated and will be removed in a future version.`n" -ForegroundColor DarkGray
}
```

- [ ] **Step 8: Run the suite; confirm it PASSES**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"`
Expected: PASS (all remaining cases).

- [ ] **Step 9: Commit**

```bash
git add Public/Start-GenAIChat.ps1 tests/Public.StartGenAIChat.Tests.ps1
git commit -m "feat: TUI-only Start-GenAIChat; remove -Classic switch, classic loop, and /classic"
```

---

### Task 4: Drop `/classic` from the TUI loop

**Files:**
- Modify: `Private/Invoke-GenAITuiLoop.ps1` (welcome line ~55, Enter-fail message ~57-61, `/classic` handler ~171, help text ~175)

**Interfaces:**
- Consumes: `Show-GenAITuiUnavailableNotice` is shown by the caller (`Start-GenAIChat`) when this returns `$false`; this task just stops the loop from advertising/handling `/classic`.

- [ ] **Step 1: Update the welcome line (~55)**

Change:
```powershell
    Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, /help for commands, /classic for line mode.' -Color 'notice-dim'
```
to:
```powershell
    Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, /help for commands.' -Color 'notice-dim'
```

- [ ] **Step 2: Update the Enter-failure path (~57-61)**

Change:
```powershell
    if (-not (Enter-GenAITui)) {
        $script:genAITuiState = $null
        Write-Host "• TUI could not start - using classic mode." -ForegroundColor DarkGray
        return $false
    }
```
to:
```powershell
    if (-not (Enter-GenAITui)) {
        $script:genAITuiState = $null
        return $false
    }
```
(The caller shows `Show-GenAITuiUnavailableNotice` on `$false`.)

- [ ] **Step 3: Remove the `/classic` handler (~171)**

Delete this line from the slash-command dispatch:
```powershell
                            if ($cmdName -eq 'classic') { return $false }
```
(Keep the `if ($cmdName -match '^(exit|quit)$') { return $true }` line directly above it.)

- [ ] **Step 4: Update the in-TUI help text (~175)**

Change:
```powershell
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native   /classic line mode' -Color 'text'
```
to:
```powershell
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native' -Color 'text'
```

- [ ] **Step 5: Verify no `classic` references remain in the loop**

Run: `pwsh -NoProfile -Command "if (Select-String -Path ./Private/Invoke-GenAITuiLoop.ps1 -Pattern 'classic' -SimpleMatch) { 'FOUND' } else { 'CLEAN' }"`
Expected: `CLEAN`.

- [ ] **Step 6: Run the full suite to confirm nothing regressed**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Test"`
Expected: 0 failures. (The TUI loop itself is CI-untested; this confirms no import/parse breakage.)

- [ ] **Step 7: Commit**

```bash
git add Private/Invoke-GenAITuiLoop.ps1
git commit -m "refactor: drop /classic from the TUI loop and its help/welcome text"
```

---

### Task 5: Delete the classic line reader, continuation, and their tests

**Files:**
- Delete: `Private/Read-GenAILine.ps1`, `Private/Resolve-GenAILineContinuation.ps1`
- Delete: `tests/Private.ResolveGenAILineContinuation.Tests.ps1`, `tests/Private.SessionDispatch.Tests.ps1`
- Modify (comment cleanup): `Private/Step-GenAILineEditor.ps1`, `Private/Get-GenAICommonPrefix.ps1`

**Interfaces:**
- Consumes: nothing — after Task 3, no live code calls `Read-GenAILine` or `Resolve-GenAILineContinuation`.

**Why delete `Private.SessionDispatch.Tests.ps1`:** it drives the now-removed classic `!` dispatch through `Start-GenAIChat`; the `!` path is exercised by the TUI loop (CI-untested) and `Invoke-GenAINativeCommand`'s own tests. Accepted coverage change (the TUI loop is in the CI-untested bucket per `CLAUDE.md`).

- [ ] **Step 1: Delete the files**

```bash
git rm Private/Read-GenAILine.ps1 Private/Resolve-GenAILineContinuation.ps1 \
       tests/Private.ResolveGenAILineContinuation.Tests.ps1 tests/Private.SessionDispatch.Tests.ps1
```

- [ ] **Step 2: Clean comment references**

In `Private/Step-GenAILineEditor.ps1` and `Private/Get-GenAICommonPrefix.ps1`, find any mention of `Read-GenAILine` (these are in comment-based help / inline comments) and reword to reference the shared editor / TUI input row instead — e.g. "Pure reducer shared by the TUI input row" rather than "by Read-GenAILine". Do not change executable code.

Run to find them: `pwsh -NoProfile -Command "Select-String -Path ./Private/Step-GenAILineEditor.ps1, ./Private/Get-GenAICommonPrefix.ps1 -Pattern 'Read-GenAILine'"`

- [ ] **Step 3: Verify no references remain in shipped code**

Run: `pwsh -NoProfile -Command "$h = Select-String -Path ./Public/*.ps1, ./Private/*.ps1 -Pattern 'Read-GenAILine','Resolve-GenAILineContinuation'; if ($h) { $h } else { 'CLEAN' }"`
Expected: `CLEAN`.

- [ ] **Step 4: Run the full suite**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Test"`
Expected: 0 failures (the deleted tests are gone; the module imports without the deleted files).

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "chore: delete classic line reader, continuation, and their tests"
```

---

### Task 6: Documentation sweep + final verification

**Files:**
- Modify: `CLAUDE.md`, `README.md`, `docs/claude-code-parity.md`, `docs/slash-autocomplete-design.md`

**Interfaces:** none (docs only). Do **not** edit files under `docs/superpowers/specs/` or `docs/superpowers/plans/` — those are historical records.

- [ ] **Step 1: Update `CLAUDE.md`**

In the TUI bullet (the line beginning "TUI (default UI; PowerShell 7.6 + a real console): the UI mode is resolved by `Get-GenAITuiMode` into Full (alt-screen) / Safe (no alt-screen …) / Classic (line mode, the floor) …"), change it to drop Classic and describe the new behavior:

```
- TUI (sole interactive UI; PowerShell 7.6 + a real console): the UI mode is resolved by
  `Get-GenAITuiMode` into Full (alt-screen) / Safe (no alt-screen — the default on pwsh 7.6.x, dodging
  the ConPTY-skew crash) / Unsupported; `POWERGENAI_FORCE_TUI` forces Full, `POWERGENAI_NOCOLOR` (or a
  redirected / no-RawUI / native-compile-fail host) resolves to Unsupported, which prints a guidance
  notice (`Show-GenAITuiUnavailableNotice`) and exits — use headless (`Start-GenAIChat -Prompt`) there.
  The screen interface has a persistent ...
```
Also remove any remaining `/classic`, `-Classic`, or `Read-GenAILine` mentions elsewhere in `CLAUDE.md` (e.g. in the `Private/` and `Public/` description lines), rewording to reference `Step-GenAILineEditor` / the TUI input row.

- [ ] **Step 2: Sweep the other docs**

In `README.md`, `docs/claude-code-parity.md`, and `docs/slash-autocomplete-design.md`, reword any classic-UI references (the classic REPL, `/classic`, `-Classic`, `Read-GenAILine`, `Resolve-GenAILineContinuation`) to describe the TUI-only model with headless as the fallback. Keep edits minimal and factual.

- [ ] **Step 3: Verify the docs no longer advertise classic**

Run: `pwsh -NoProfile -Command "Select-String -Path ./CLAUDE.md, ./README.md, ./docs/claude-code-parity.md, ./docs/slash-autocomplete-design.md -Pattern 'Read-GenAILine','/classic','-Classic','classic line'"`
Expected: no matches (historical `docs/superpowers/**` files are intentionally untouched and not in this list).

- [ ] **Step 4: Full suite + lint**

Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Test"`
Expected: 0 failures.
Run: `pwsh -NoProfile -Command "& ./build.ps1 -Task Lint"`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable).

- [ ] **Step 5: Commit**

```bash
git add CLAUDE.md README.md docs/claude-code-parity.md docs/slash-autocomplete-design.md
git commit -m "docs: TUI is the sole interactive UI; drop classic/line-mode references"
```

---

## Self-Review

**1. Spec coverage:**
- Resolver `Full`/`Safe`/`Unsupported` + exact order → Task 1. ✅
- `NOCOLOR` → Unsupported → headless → Task 1 (label) + Task 3 (route). ✅
- Unsupported / late-failure → `Show-GenAITuiUnavailableNotice` → Task 2 (helper) + Task 3/4 (wiring). ✅
- Hard-remove `-Classic` + `/classic` → Task 3 (param/command) + Task 4 (loop handler). ✅
- `Test-GenAITuiSupported` shim retained → Task 1. ✅
- Delete `Read-GenAILine`, `Resolve-GenAILineContinuation`, classic loop + tests → Task 3 (loop) + Task 5 (files/tests). ✅
- Keep `Step-GenAILineEditor` + headless → untouched (verified by Task 5 comment-only edits + headless early-return left intact). ✅
- Docs + full suite + lint 0 errors → Task 6. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Each code step shows exact before/after; deletion/doc steps give explicit verification greps. (Comment/doc rewording steps are intentionally prose because the surrounding text varies — each carries a grep that must return clean.)

**3. Type/name consistency:** Mode strings `'Full'`/`'Safe'`/`'Unsupported'` used identically across Tasks 1/3. `Show-GenAITuiUnavailableNotice` (no params, returns nothing) defined in Task 2, called in Tasks 3 & 4-wiring. `Invoke-GenAITuiLoop` contract (`$true` exit / `$false` late-failure) consistent between Task 3 (caller) and Task 4 (callee). `Get-GenAITuiMode` mocked as `'Unsupported'`/`'Full'` in Task 3 tests matches Task 1's return values.

# Remove the Classic (line-mode) UI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the classic line-mode REPL so the TUI is the sole interactive front-end; hosts that cannot run the TUI hard-fail with guidance, and the headless `-Prompt` path stays intact.

**Architecture:** `Start-GenAIChat` keeps its headless early-return, then either runs `Invoke-GenAITuiLoop` (when `Test-GenAITuiSupported` is `$true`) or prints a guidance notice and returns. The duplicated classic input-dispatcher, the `Read-GenAILine` line reader, the backslash-continuation helper, the `-Classic` switch, and the deprecated `/classic` command are deleted. A small shared notice helper (`Show-GenAITuiUnavailableNotice`) prints the hard-fail guidance from both call sites.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Module loader (`PowerGenAI.psm1`) dot-sources `Private/*.ps1` then `Public/*.ps1` by glob, so deleting a file removes it from load with no manifest change (`PowerGenAI.psd1` references neither deleted function).

## Global Constraints

- PowerShell 7.6+ only; modern syntax (`??`, `?.`, ternary) is welcome.
- Each `Public\*.ps1` self-registers its slash command via `Register-GenAISlashCommand` at the bottom of the file.
- File encoding UTF-8; BOM optional. Do not churn existing BOMs.
- Tests never hit the network or the real host: mock `Invoke-RestMethod`/`Invoke-GenAIRestCall` (or higher wrappers) and never write real user data — session IO goes to `TestDrive` via a mocked `Get-GenAISessionPath`, and `Invoke-GenAIConversationMigration` is mocked to `0` in `Start-GenAIChat` tests.
- Lint must stay at 0 Error-severity findings (`./build.ps1 -Task Lint`); the build fails only on Error.
- Commit trailer ends EXACTLY with: `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
- ASCII only in source/comments (an em-dash trips a PSScriptAnalyzer warning); use a hyphen.
- Run a single test file under pwsh with:
  `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<File>.Tests.ps1 -Output Detailed"`
- Run the full suite + lint with: `./build.ps1 -Task Test` and `./build.ps1 -Task Lint`.

## Spec reference

`docs/superpowers/specs/2026-06-22-remove-classic-ui-design.md` (approved).

## Notes that refine the spec (read before starting)

The spec's testing section said "re-point the stranded dispatcher tests at the existing testable units." Investigation found those units are **already** tested directly and exhaustively:

- `tests/Private.InvokeGenAIChatTurn.Tests.ps1` covers streaming, buffered fallback, no-history-poison, streaming-disabled, and history commit — i.e. everything the classic-driven gateway/streaming/history tests in `Public.StartGenAIChat.Tests.ps1` asserted.
- `tests/Public.NativeCommandCwd.Tests.ps1` covers `Invoke-GenAINativeCommand -WorkingDirectory` (runs in the directory, restores cwd) — i.e. exactly what `tests/Private.SessionDispatch.Tests.ps1` asserted via the classic loop.

So "re-point" is realized as: **delete the now-redundant classic-driven tests** rather than recreate near-duplicate copies (which a reviewer would flag as duplication). Command-routing coverage is re-pointed to a direct registry lookup, and a new hard-fail test is added. This preserves all meaningful coverage with no duplication — the spec's stated intent.

One further refinement: `Invoke-GenAITuiLoop` keeps a boolean return, but its meaning changes from "fall back to classic" to "ended normally vs. could-not-start." `Start-GenAIChat` persists the session and prints "Goodbye" only on a normal end (`$true`); on a late native-layer failure (`$false`) the loop already printed the guidance notice, so the caller stays silent. This minimal branch (vs. the spec's "caller does not branch") avoids printing "Goodbye" immediately after a "cannot start" notice.

## File Structure

- `Public/Start-GenAIChat.ps1` — MODIFY: drop `-Classic`; replace the unsupported branch with a hard-fail gate (notice + `return`); delete the classic `while` loop; simplify the post-loop tail; drop the `/classic` registration; refresh the CBH/comments.
- `Private/Invoke-GenAITuiLoop.ps1` — MODIFY: add `Show-GenAITuiUnavailableNotice`; remove the `/classic` dispatch; refresh welcome/help text; route the `Enter-GenAITui` failure through the notice helper.
- `Private/Read-GenAILine.ps1` — DELETE (classic-only line reader).
- `Private/Resolve-GenAILineContinuation.ps1` — DELETE (classic-only continuation).
- `Private/Get-GenAICommonPrefix.ps1` — MODIFY: one stale doc-comment line.
- `Private/Step-GenAILineEditor.ps1` — MODIFY: two stale doc-comment lines.
- `tests/Private.TuiUnavailableNotice.Tests.ps1` — CREATE (helper test).
- `tests/Public.StartGenAIChat.Tests.ps1` — REWRITE (hard-fail + registry routing; drop classic-driven cases).
- `tests/Private.ResolveGenAILineContinuation.Tests.ps1` — DELETE.
- `tests/Private.SessionDispatch.Tests.ps1` — DELETE (redundant with `Public.NativeCommandCwd.Tests.ps1`).
- `tests/Private.StepGenAILineEditor.Tests.ps1` — MODIFY: one stale comment line (optional, low-risk).
- Docs: `CLAUDE.md`, `README.md`, `docs/claude-code-parity.md`, `docs/slash-autocomplete-design.md` — MODIFY.

---

### Task 1: TUI-unavailable notice helper

**Files:**
- Modify: `Private/Invoke-GenAITuiLoop.ps1` (add a new function at the top of the file, above `function Invoke-GenAITuiLoop`)
- Test: `tests/Private.TuiUnavailableNotice.Tests.ps1` (create)

**Interfaces:**
- Produces: `Show-GenAITuiUnavailableNotice` — no parameters, returns `$null`, writes the guidance block via `Write-Host`. Called by `Invoke-GenAITuiLoop` (Task 3) and `Start-GenAIChat` (Task 2).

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
            $all | Should -Match 'real console'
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

- [ ] **Step 2: Run it and confirm it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiUnavailableNotice.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Show-GenAITuiUnavailableNotice` is not recognized.

- [ ] **Step 3: Add the helper**

At the very top of `Private/Invoke-GenAITuiLoop.ps1`, before `function Invoke-GenAITuiLoop {`, insert:

```powershell
function Show-GenAITuiUnavailableNotice {
    <#
    .SYNOPSIS
        Prints the guidance shown when the interactive TUI cannot run on this host.
    .DESCRIPTION
        The TUI is the only interactive front-end. When it cannot run (no real console, redirected
        I/O, POWERGENAI_NOCOLOR set, or a late native-layer failure), this is the single message the
        user sees - it points at a VT-capable host and the headless -Prompt escape hatch. Shared by
        Start-GenAIChat (pre-flight gate) and Invoke-GenAITuiLoop (late Enter-GenAITui failure).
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

- [ ] **Step 4: Run the test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiUnavailableNotice.Tests.ps1 -Output Detailed"`
Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add Private/Invoke-GenAITuiLoop.ps1 tests/Private.TuiUnavailableNotice.Tests.ps1
git commit -m "feat: add Show-GenAITuiUnavailableNotice guidance helper"
```

---

### Task 2: Hard-fail gate in Start-GenAIChat; remove the classic loop, -Classic, and /classic

**Files:**
- Modify: `Public/Start-GenAIChat.ps1`
- Test: `tests/Public.StartGenAIChat.Tests.ps1` (rewrite)

**Interfaces:**
- Consumes: `Show-GenAITuiUnavailableNotice` (Task 1); `Test-GenAITuiSupported` (unchanged, same file); `Invoke-GenAITuiLoop -Model <string> -MaxHistoryTokens <int>` returning `[bool]` (`$true` = normal end).
- Produces: `Start-GenAIChat` with no `-Classic` parameter; no `/classic` command registered.

This task changes one source file and its test together because the test file references `-Classic` and `Read-GenAILine`, both of which this task removes.

- [ ] **Step 1: Rewrite the test to express the new behavior (failing)**

Replace the entire contents of `tests/Public.StartGenAIChat.Tests.ps1` with:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Start-GenAIChat hard-fail when the TUI is unavailable' {
    It 'shows the guidance notice and does not enter the interactive loop' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $false }
            Mock Show-GenAITuiUnavailableNotice { }
            Mock Invoke-GenAITuiLoop { $true }

            Start-GenAIChat -PersistHistory:$false | Out-Null

            Should -Invoke Show-GenAITuiUnavailableNotice -Times 1 -Exactly
            Should -Invoke Invoke-GenAITuiLoop -Times 0 -Exactly
        }
    }
}

Describe 'Start-GenAIChat command registry' {
    It 'does not register the removed /classic command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('classic') | Should -BeFalse
        }
    }
    It 'registers /copy' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('copy') | Should -BeTrue
        }
    }
    It '/copy puts the last assistant reply on the clipboard' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'q' },
                @{ role = 'assistant'; content = 'the answer' }
            )
            Mock Set-Clipboard { }
            Mock Write-Host { }
            & $script:GenAISlashCommands['copy'].Action ''
            Should -Invoke Set-Clipboard -Times 1 -Exactly -ParameterFilter { $Value -eq 'the answer' }
        }
    }
    It 'routes /models to an Action command that does not hit the gateway' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('models') | Should -BeTrue
            $script:GenAISlashCommands['models'].Type | Should -Be 'Action'
            Mock Get-GenAIModels { }
            Mock Invoke-GenAIRestCall { }
            & $script:GenAISlashCommands['models'].Action ''
            Should -Invoke Get-GenAIModels -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }
}

Describe 'Start-GenAIChat session activation' {
    It 'creates and activates a default session when none exist' {
        InModuleScope PowerGenAI {
            $script:root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:root }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $true }
            Mock Invoke-GenAITuiLoop { $true }   # end immediately
            Start-GenAIChat | Out-Null
            $script:genAIActiveSession | Should -Not -BeNullOrEmpty
            $script:genAIActiveSession.Name | Should -Be 'default'
        }
    }
    It 'activates the most-recently-used session when one exists' {
        InModuleScope PowerGenAI {
            $script:root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:root }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $true }; Mock Invoke-GenAITuiLoop { $true }
            # The launch picker shell needs a real console / ReadKey (unavailable under Pester); mock it.
            Mock Show-GenAISessionPicker { @{ Action = 'resume'; Name = 'recent' } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'recent' -WorkingDir $p -Model 'm' -Now '2026-06-18T10:00:00')
            Start-GenAIChat | Out-Null
            $script:genAIActiveSession.Name | Should -Be 'recent'
        }
    }
    It 'persists the active session conversation on a normal TUI exit' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Get-GenAISessionList { @() }            # force default-session creation
            Mock Test-GenAITuiSupported { $true }
            # The loop runs two turns then ends normally; simulate by committing history and returning $true.
            Mock Invoke-GenAITuiLoop {
                $script:genAIChatHistory = @(
                    @{ role = 'user'; content = 'hello there' },
                    @{ role = 'assistant'; content = 'hi back' }
                )
                $true
            }

            Start-GenAIChat -Stream:$false -PersistHistory:$false | Out-Null

            $script:genAIActiveSession | Should -Not -BeNullOrEmpty
            $saved = Import-GenAISession -Name $script:genAIActiveSession.Name
            @($saved.Messages).Count | Should -Be 2
            $saved.Messages[0].role | Should -Be 'user'
            $saved.Messages[1].role | Should -Be 'assistant'
        }
    }
}

Describe 'Start-GenAIChat TUI session-state initialization' {
    # Regression: the session vars the TUI loop reads (and its turns depend on) must be initialized
    # BEFORE Invoke-GenAITuiLoop is entered.
    It 'initializes model/stream/history before entering the TUI loop' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $true }

            $script:genAIActiveModel = $null
            $script:genAIStreamEnabled = $null
            $script:genAIChatHistory = $null
            $script:genAIInputHistory = $null

            $script:capModel = $null; $script:capStream = $null; $script:capHist = 'unset'; $script:capInput = 'unset'
            Mock Invoke-GenAITuiLoop {
                $script:capModel = $script:genAIActiveModel
                $script:capStream = $script:genAIStreamEnabled
                $script:capHist = $script:genAIChatHistory
                $script:capInput = $script:genAIInputHistory
                return $true
            }

            Start-GenAIChat -Model 'init-probe-model' -Stream:$true -PersistHistory:$false | Out-Null

            Should -Invoke Invoke-GenAITuiLoop -Times 1 -Exactly
            $script:capModel  | Should -Be 'init-probe-model'
            $script:capStream | Should -BeTrue
            $script:capHist   | Should -Not -Be 'unset'
            @($script:capInput).Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"`
Expected: FAIL — `/classic` still registered (ContainsKey is true), `Show-GenAITuiUnavailableNotice` not called on the unsupported path (the old code falls through to the classic loop), etc.

- [ ] **Step 3: Remove the `-Classic` parameter**

In `Public/Start-GenAIChat.ps1`, delete the parameter line:

```powershell
        [switch]$Classic,
```

- [ ] **Step 4: Replace the unsupported branch with the hard-fail gate**

Replace these lines (currently after the project-context block, ~66-70):

```powershell
    $useTui = -not $Classic
    if ($useTui -and -not (Test-GenAITuiSupported)) {
        Write-Host "• TUI unavailable on this host - using classic mode." -ForegroundColor DarkGray
        $useTui = $false
    }
```

with:

```powershell
    # The TUI is the only interactive front-end. If it cannot run on this host (no real console,
    # redirected I/O, or POWERGENAI_NOCOLOR set), hard-fail with guidance instead of degrading.
    if (-not (Test-GenAITuiSupported)) {
        Show-GenAITuiUnavailableNotice
        return
    }
```

- [ ] **Step 5: Refresh the session-state init comment**

Replace this comment block (currently ~77-80):

```powershell
    # Session state - initialized BEFORE the TUI loop so the TUI (which reads genAIInputHistory /
    # genAIHistoryFile and runs turns against genAIActiveModel / genAIStreamEnabled) and the classic
    # REPL share ONE initialization. Falling through TUI -> /classic then keeps the same live state
    # (conversation, model, stream toggle, input history) instead of resetting it.
```

with:

```powershell
    # Session state - initialized BEFORE the TUI loop, which reads genAIInputHistory / genAIHistoryFile
    # and runs turns against genAIActiveModel / genAIStreamEnabled.
```

- [ ] **Step 6: Drop the `$useTui` guard on the launch picker**

Replace (currently ~110):

```powershell
    $showPicker = ($useTui -and [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
```

with:

```powershell
    $showPicker = ([string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
```

- [ ] **Step 7: Replace the TUI-call-plus-classic-loop tail**

Replace everything from the `if ($useTui) {` block through the end of the classic `while` loop and its trailing `Save-GenAIActiveSession` (currently ~133 through the closing `}` of the function at ~248) with:

```powershell
    # Run the full-screen TUI session. It returns $true on a normal end (/exit, /quit) and $false on a
    # late native-layer failure (the loop already showed the guidance notice). Persist and say goodbye
    # only on a normal end.
    if (Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens $MaxHistoryTokens) {
        Save-GenAIActiveSession
        Write-Host "`nEnding session. Goodbye!`n" -ForegroundColor DarkGray
    }
}
```

Confirm the function now ends here and the entire classic `while ($true) { ... }` block is gone (it contained `Read-GenAILine`, the `#`/`!`/`/` dispatcher, the help block, and the AI-processing block).

- [ ] **Step 8: Remove the `/classic` registration**

Delete this block (currently ~289-291):

```powershell
Register-GenAISlashCommand -Name 'classic' -Description 'Drop to the classic line-mode REPL (deprecated; TUI sessions only)' -Type 'Action' -Action {
    Write-Host "`n• Classic mode is deprecated and will be removed in a future version.`n" -ForegroundColor DarkGray
}

```

- [ ] **Step 9: Refresh the `.DESCRIPTION` to drop the classic/Read-GenAILine wording**

Replace the `.DESCRIPTION` paragraph in the CBH (currently ~5-9):

```
        The main entry point. Renders the banner, then loops: read a line (with Tab-completion via
        Read-GenAILine), dispatch slash commands (/help, /models, /buildfeature, …), run native
        PowerShell via the '!' prefix, or send the input to the AI as a chat turn. Conversation
        history is kept for the session and committed only on a successful gateway response.
```

with:

```
        The main entry point. Renders the banner, then runs the full-screen TUI session
        (Invoke-GenAITuiLoop): dispatch slash commands (/help, /models, /buildfeature, ...), run native
        PowerShell via the '!' prefix, or send input to the AI as a chat turn. A non-empty -Prompt runs
        one headless turn instead. Hosts without a real console (or with POWERGENAI_NOCOLOR set) get a
        guidance notice and exit. Conversation history is committed only on a successful gateway response.
```

- [ ] **Step 10: Run the reworked test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"`
Expected: PASS (all cases). If `Invoke-GenAITuiLoop` is reported as an unknown command in a mock, confirm the helper from Task 1 merged and the module re-imported cleanly.

- [ ] **Step 11: Commit**

```bash
git add Public/Start-GenAIChat.ps1 tests/Public.StartGenAIChat.Tests.ps1
git commit -m "feat: TUI-only Start-GenAIChat with hard-fail on unsupported hosts"
```

---

### Task 3: Clean the TUI loop (drop /classic, fix welcome/help, route Enter failure through the notice)

**Files:**
- Modify: `Private/Invoke-GenAITuiLoop.ps1`
- Test: `tests/Private.TuiStateShadow.Tests.ps1` (run only — must still pass; do not edit)

**Interfaces:**
- Consumes: `Show-GenAITuiUnavailableNotice` (Task 1).
- Produces: `Invoke-GenAITuiLoop` returning `$true` (normal end) or `$false` (late `Enter-GenAITui` failure, after showing the notice). No `/classic` handling.

- [ ] **Step 1: Update the welcome line**

In `Private/Invoke-GenAITuiLoop.ps1`, replace (currently ~53):

```powershell
    Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, /help for commands, /classic for line mode.' -Color 'notice-dim'
```

with:

```powershell
    Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, or /help for commands.' -Color 'notice-dim'
```

- [ ] **Step 2: Route the Enter-GenAITui failure through the notice helper**

Replace (currently ~55-59):

```powershell
    if (-not (Enter-GenAITui)) {
        $script:genAITuiState = $null
        Write-Host "• TUI could not start - using classic mode." -ForegroundColor DarkGray
        return $false
    }
```

with:

```powershell
    if (-not (Enter-GenAITui)) {
        $script:genAITuiState = $null
        Show-GenAITuiUnavailableNotice
        return $false
    }
```

- [ ] **Step 3: Remove the /classic dispatch**

Delete this line from the dispatcher (currently ~169):

```powershell
                            if ($cmdName -eq 'classic') { return $false }
```

- [ ] **Step 4: Drop the /classic mention from the in-TUI help text**

Replace (currently ~173):

```powershell
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native   /classic line mode' -Color 'text'
```

with:

```powershell
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native' -Color 'text'
```

- [ ] **Step 5: Run the TUI state-shadow regression test and confirm it still passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiStateShadow.Tests.ps1 -Output Detailed"`
Expected: PASS. This test parses the loop's `$state = @{ ... }` hashtable (lines ~24-39), which this task does not touch, so it must stay green. If it fails, an edit landed inside the state block by mistake — revert that edit.

- [ ] **Step 6: Commit**

```bash
git add Private/Invoke-GenAITuiLoop.ps1
git commit -m "refactor: drop /classic from the TUI loop; use the unavailable notice"
```

---

### Task 4: Delete classic-only source + redundant tests; fix stale comments

**Files:**
- Delete: `Private/Read-GenAILine.ps1`
- Delete: `Private/Resolve-GenAILineContinuation.ps1`
- Delete: `tests/Private.ResolveGenAILineContinuation.Tests.ps1`
- Delete: `tests/Private.SessionDispatch.Tests.ps1`
- Modify: `Private/Get-GenAICommonPrefix.ps1` (one comment line)
- Modify: `Private/Step-GenAILineEditor.ps1` (two comment lines)
- Modify: `tests/Private.StepGenAILineEditor.Tests.ps1` (one comment line)

**Interfaces:** none produced/consumed (deletions + comments). `Get-GenAICommonPrefix` and `Step-GenAILineEditor` remain in use by the TUI (autocomplete LCP and the pinned input row); only their doc-comments referencing the now-deleted `Read-GenAILine` change.

- [ ] **Step 1: Confirm nothing live references the files to be deleted**

Run:
```bash
grep -rn "Read-GenAILine\|Resolve-GenAILineContinuation" --include=*.ps1 --include=*.psm1 --include=*.psd1 .
```
Expected: matches appear ONLY in (a) the four files being deleted, and (b) the three comment lines fixed in this task. If any executable reference appears elsewhere (e.g. in `Public/` or another `Private/` function body), STOP and report — the earlier tasks left a dangling call.

- [ ] **Step 2: Delete the classic-only source and redundant tests**

```bash
git rm Private/Read-GenAILine.ps1 Private/Resolve-GenAILineContinuation.ps1 tests/Private.ResolveGenAILineContinuation.Tests.ps1 tests/Private.SessionDispatch.Tests.ps1
```

(Rationale for the two test deletions: `tests/Private.ResolveGenAILineContinuation.Tests.ps1` covers a deleted function; `tests/Private.SessionDispatch.Tests.ps1` asserts `Invoke-GenAINativeCommand -WorkingDirectory`, already covered directly by `tests/Public.NativeCommandCwd.Tests.ps1`.)

- [ ] **Step 3: Fix the stale comment in `Get-GenAICommonPrefix.ps1`**

Replace (currently ~6):

```
        Used by Read-GenAILine's Tab-completion to fill the common prefix of multiple matching
```

with:

```
        Used by the TUI input row's Tab-completion to fill the common prefix of multiple matching
```

- [ ] **Step 4: Fix the stale comments in `Step-GenAILineEditor.ps1`**

Replace (currently ~6):

```
        The testable core of Read-GenAILine. Given the current editor state, a key (virtual-key code
```

with:

```
        The testable core of the interactive line editor (used by the TUI input row). Given the current editor state, a key (virtual-key code
```

and replace (currently ~9):

```
        sorted candidate Matches. No console I/O - Read-GenAILine renders the returned state.
```

with:

```
        sorted candidate Matches. No console I/O - the TUI input row renders the returned state.
```

- [ ] **Step 5: Fix the stale comment in `tests/Private.StepGenAILineEditor.Tests.ps1`**

Replace (currently ~6):

```
# Helper to build an initial editor state, mirroring how Read-GenAILine seeds it.
```

with:

```
# Helper to build an initial editor state, mirroring how the TUI input row seeds it.
```

- [ ] **Step 6: Run the full suite and lint**

Run: `./build.ps1 -Task Test`
Expected: green. The suite count drops by the deleted tests (Resolve continuation + SessionDispatch) and rises by the Task 1 helper test; net should be approximately the prior ~875 minus the removed cases, 0 failures.

Run: `./build.ps1 -Task Lint`
Expected: 0 Error-severity findings.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "chore: delete classic-only line reader, continuation, and redundant tests"
```

---

### Task 5: Update documentation

**Files:**
- Modify: `CLAUDE.md`
- Modify: `README.md`
- Modify: `docs/claude-code-parity.md`
- Modify: `docs/slash-autocomplete-design.md`

**Interfaces:** none (docs only; no tests).

- [ ] **Step 1: Find every classic/line-mode reference in docs**

Run:
```bash
grep -rniE "classic|line mode|line-mode|Read-GenAILine|Resolve-GenAILineContinuation" CLAUDE.md README.md docs/claude-code-parity.md docs/slash-autocomplete-design.md
```
Use the results to drive the edits below; fix any match not explicitly listed here in the same spirit (remove the classic affordance; state the TUI is the sole interactive UI with a hard-fail on unsupported hosts).

- [ ] **Step 2: Update `README.md`**

For each match, remove the classic/line-mode affordance and the `-Classic` / `/classic` references. Concretely:
- The "TUI ... the now-deprecated `/classic` line mode automatically" sentence (~24): drop the `/classic` clause.
- "Any console works; limited hosts get classic line mode." (~56): replace with "A VT-capable console is required; unsupported hosts get a guidance notice and exit (use `-Prompt` for scripted runs)."
- "`/classic` drops to line mode for the session; `Start-GenAIChat -Classic` starts there." (~122-123): delete these sentences.
- The `/classic` command-table row (~135): delete the row.
- The deprecation note block (~271): delete it.
- The troubleshooting bullet "TUI didn't start / using classic mode ... Classic mode is fully functional." (~337-338): replace with: "**TUI didn't start** - the host lacks a real console (ISE, some IDE terminals) or `POWERGENAI_NOCOLOR` is set. PowerGenAI prints a guidance notice and exits; run it in Windows Terminal/conhost, unset `POWERGENAI_NOCOLOR`, or use `Start-GenAIChat -Prompt \"<text>\"` for scripted/one-shot use."

- [ ] **Step 3: Update `CLAUDE.md`**

- In the `Start-GenAIChat` / TUI description, remove "`/classic` to drop to line mode (auto-fallback on hosts without a console)" and similar; state the TUI is the sole interactive UI and unsupported hosts (incl. `POWERGENAI_NOCOLOR`) get a guidance notice and exit, with headless `-Prompt` as the scripted path.
- Remove any standalone `/classic` mention from the commands prose.

- [ ] **Step 4: Update `docs/claude-code-parity.md` and `docs/slash-autocomplete-design.md`**

- `docs/claude-code-parity.md` (~27): remove the `/classic` reference.
- `docs/slash-autocomplete-design.md` (~17): remove the `/classic` reference.

- [ ] **Step 5: Verify no stray classic references remain**

Run:
```bash
grep -rniE "/classic|-Classic|classic line mode|classic mode|Read-GenAILine" CLAUDE.md README.md docs/claude-code-parity.md docs/slash-autocomplete-design.md
```
Expected: no matches (or only historical-changelog lines if any exist; leave dated changelog entries intact).

- [ ] **Step 6: Commit**

```bash
git add CLAUDE.md README.md docs/claude-code-parity.md docs/slash-autocomplete-design.md
git commit -m "docs: TUI is the sole interactive UI; drop classic/line-mode references"
```

---

## Self-Review

**1. Spec coverage:**
- Delete `Read-GenAILine` / continuation helper / continuation test → Task 4. ✅
- Hard-fail with guidance when TUI can't run → Tasks 1 (notice) + 2 (gate). ✅
- `POWERGENAI_NOCOLOR` folds into TUI-unsupported (no new branch) → Task 2 relies on the existing `Test-GenAITuiSupported` behavior; covered by the hard-fail test. ✅
- Keep shared editor/turn/headless components → none deleted; confirmed by Task 4 Step 1 grep. ✅
- Headless `-Prompt` intact → untouched (early return at top of `Start-GenAIChat`); `.DESCRIPTION` updated to mention it. ✅
- Remove `-Classic` and `/classic` → Task 2. ✅
- TUI loop: drop `/classic`, refresh text, Enter-failure notice → Task 3. ✅
- Test rework (SessionDispatch → existing unit; StartGenAIChat drop classic cases + add hard-fail) → Tasks 2 + 4, with the redundancy rationale documented. ✅
- Docs → Task 5. ✅

**2. Placeholder scan:** No "TBD"/"handle errors"/"similar to". Every code step shows the exact before/after. ✅

**3. Type/name consistency:** `Show-GenAITuiUnavailableNotice` (no params, returns `$null`) defined in Task 1 and called identically in Tasks 2-3. `Invoke-GenAITuiLoop` keeps `-Model`/`-MaxHistoryTokens` and a `[bool]` return, consumed consistently in Task 2. `Test-GenAITuiSupported` unchanged. ✅

## Execution Handoff

Plan complete and saved to `docs/superpowers/plans/2026-06-22-remove-classic-ui.md`. Two execution options:

1. **Subagent-Driven (recommended)** - a fresh subagent per task, review between tasks, fast iteration.
2. **Inline Execution** - execute tasks in this session with checkpoints.

Which approach?

# Session Finishing (Sub-project C) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Finish the sessions epic: a launch-time session picker, graceful deprecation of the old conversation commands, per-turn crash-safety + sort hardening, and the deferred Sub-project B cleanups.

**Architecture:** Pure helpers (picker render/reduce, hardened sort, deprecated-command filter) sit under thin interactive/startup glue. The picker is a pre-loop console screen (before the TUI alt-screen) gated on `$useTui`; deprecation is a registry flag honored by `/help` and the slash dropdown; crash-safety adds a `Save-GenAIActiveSession` after each turn.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** New helpers in `Private/`. Modern syntax welcome.
- **Pure helpers take values and return values; no I/O in them.** Only the picker shell, startup wiring, and loop touch live `$script:*` state or the console.
- **Tests never hit the network/host/console.** Pester 5, `InModuleScope PowerGenAI`. Mock `Get-GenAISessionList`/`Get-GenAISessionPath`/`Write-Host` as needed; use TestDrive for registry I/O.
- **Regression-safe.** Existing tests must stay green. The picker is gated on `$useTui`; existing `Start-GenAIChat` tests run with `useTui=$false` (no real console), so they never reach the picker.
- **Picker:** appears only when `$useTui -and -not $env:POWERGENAI_NO_PICKER -and sessions ≥ 1`; most-recent preselected; 0 sessions → create `default` and launch; headless already returns before this point.
- **Deprecation is notice-only:** the six conversation commands keep working; the `conversations\` store is untouched.
- **Reuse existing helpers:** `Switch-GenAISessionTo`, `Save-GenAIActiveSession`, `Import-GenAISession`, `New-GenAISessionRecord`, `Save-GenAISession`, `Get-GenAISessionList`.
- **Lint:** `Invoke-ScriptAnalyzer -Path ./<file> -Settings ./PSScriptAnalyzerSettings.psd1` → 0 Errors.
- **One commit per task**, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
  `git add` the impl file(s) AND any test file; verify `git show --stat HEAD` lists them.
- Run one test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`

## File Structure

- `Private/Get-GenAITuiContentWidth.ps1` (modify) — drop the hardcoded `28` fallback (M2).
- `Private/Update-GenAITuiState.ps1` (modify) — remove dead `SessionPanelToggle` case (m-a).
- `Public/Set-GenAISession.ps1` (modify) — `/session panel` clears `Focused` on hide (m-a); drop `new` double-save (C).
- `Private/Get-GenAISessionList.ps1` (modify) — parsed-datetime sort (C).
- `Private/Register-GenAISlashCommand.ps1` (modify) — `-Deprecated` switch (B).
- `Private/Get-GenAITuiAutocomplete.ps1` (modify) — filter deprecated from the dropdown (B).
- The six conversation command files (modify) — `-Deprecated` + notice (B).
- `Private/Invoke-GenAITuiLoop.ps1` (modify) — `Deprecated` in CommandMeta, `/help` filter (B), per-turn save (C).
- `Public/Start-GenAIChat.ps1` (modify) — classic `/help` filter (B), picker wiring (A), per-turn save (C).
- `Private/Format-GenAISessionPicker.ps1` (create) — pure `Format-GenAISessionPicker` + `Step-GenAISessionPicker` (A).
- `Private/Show-GenAISessionPicker.ps1` (create) — thin ReadKey/print shell (A).
- Tests: `tests/Private.SessionPicker.Tests.ps1` (new); additions to `tests/Private.TuiContentWidth.Tests.ps1`, `tests/Private.TuiState.Tests.ps1`, `tests/Public.Session.Tests.ps1`, `tests/Private.SessionList.Tests.ps1`, `tests/Private.TuiAutocomplete.Tests.ps1`, `tests/Module.Tests.ps1` (or a new deprecation test file).

---

### Task 1: B-cleanup M1+M2 — content-width

**Files:**
- Modify: `Private/Get-GenAITuiContentWidth.ps1`
- Test: `tests/Private.TuiContentWidth.Tests.ps1`

**Interfaces:**
- Produces (unchanged signature): `Get-GenAITuiContentWidth -State <hashtable> -> [int]`. After this task, a visible panel with `Width ≤ 0` yields **no split** (returns full width) instead of defaulting to 28.

- [ ] **Step 1: Update the zero-width test and add the boundary test.** In `tests/Private.TuiContentWidth.Tests.ps1`, REPLACE the existing test block:

```powershell
    It 'defaults panel width to 28 when zero/missing' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $true; Width = 0 } } | Should -Be 71
        }
    }
```
with these two:
```powershell
    It 'treats a zero/missing panel width as no split (full width)' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $true; Width = 0 } } | Should -Be 100
        }
    }
    It 'reserves columns at the exact 50-column boundary' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 50; SessionPanel = @{ Visible = $true; Width = 28 } } | Should -Be 21
        }
    }
```

- [ ] **Step 2: Run → the zero-width test fails (still returns 71); boundary test passes.**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiContentWidth.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Remove the 28 fallback.** In `Private/Get-GenAITuiContentWidth.ps1`, change the body:

```powershell
    $W = [Math]::Max(20, [int]$State.Width)
    $sp = $State.SessionPanel
    if ($sp -and [bool]$sp.Visible -and $W -ge 50) {
        $pw = [int]$sp.Width
        if ($pw -le 0) { $pw = 28 }
        return $W - $pw - 1
    }
    return $W
```
to:
```powershell
    $W = [Math]::Max(20, [int]$State.Width)
    $sp = $State.SessionPanel
    if ($sp -and [bool]$sp.Visible -and $W -ge 50) {
        $pw = [int]$sp.Width
        if ($pw -gt 0) { return $W - $pw - 1 }   # a non-positive width means no panel column -> no split
    }
    return $W
```

- [ ] **Step 4: Run → PASS (all content-width tests).** Lint the impl file → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITuiContentWidth.ps1 tests/Private.TuiContentWidth.Tests.ps1
git commit -m "refactor: drop hardcoded sidebar-width fallback; add 50-col boundary test

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 2: B-cleanup m-a — remove dead SessionPanelToggle; /session panel clears Focused

**Files:**
- Modify: `Private/Update-GenAITuiState.ps1`, `Public/Set-GenAISession.ps1`
- Test: `tests/Private.TuiState.Tests.ps1`, `tests/Public.Session.Tests.ps1`

**Interfaces:**
- The `SessionPanelToggle` action no longer exists (it was never dispatched). `/session panel` hiding the panel now also clears `$script:genAITuiState.SessionPanel.Focused`.

- [ ] **Step 1: Split the reducer test.** In `tests/Private.TuiState.Tests.ps1`, find the test:

```powershell
    It 'blur clears focus and toggle flips visibility' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionBlur' }).State.SessionPanel.Focused | Should -BeFalse
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type='SessionPanelToggle' }
            $r.State.SessionPanel.Visible | Should -BeFalse
            $r.State.SessionPanel.Focused | Should -BeFalse
        }
    }
```
and REPLACE it with (drop the toggle assertions — that action is being removed):
```powershell
    It 'blur clears focus' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionBlur' }).State.SessionPanel.Focused | Should -BeFalse
        }
    }
```

- [ ] **Step 2: Add the /session panel focus-clear test.** Append to `tests/Public.Session.Tests.ps1` (inside the existing `Describe 'Set-GenAISession panel subcommand'` block, or as a new `It` in it):

```powershell
    It 'clears panel focus when hiding the panel' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ SessionPanel = @{ Visible = $true; Focused = $true } }
            $script:genAITuiForceRepaint = $false
            Set-GenAISession -CommandInput 'panel' 6>$null   # hide
            $script:genAITuiState.SessionPanel.Visible | Should -BeFalse
            $script:genAITuiState.SessionPanel.Focused | Should -BeFalse
        }
    }
```

- [ ] **Step 3: Run both test files → the toggle reference is gone (TuiState passes) and the new Public.Session test FAILS (Focused stays true).**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiState.Tests.ps1 -Output Detailed"`
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Session.Tests.ps1 -Output Detailed"`

- [ ] **Step 4: Remove the dead reducer case.** In `Private/Update-GenAITuiState.ps1`, DELETE the entire `'SessionPanelToggle'` case:

```powershell
        'SessionPanelToggle' {
            if ($State.SessionPanel) {
                $State.SessionPanel.Visible = -not [bool]$State.SessionPanel.Visible
                if (-not [bool]$State.SessionPanel.Visible) { $State.SessionPanel.Focused = $false }
            }
        }
```

- [ ] **Step 5: Clear Focused on hide in `/session panel`.** In `Public/Set-GenAISession.ps1`, the `'panel'` case currently reads:

```powershell
        'panel' {
            if ($script:genAITuiState -and $script:genAITuiState.SessionPanel) {
                $script:genAITuiState.SessionPanel.Visible = -not [bool]$script:genAITuiState.SessionPanel.Visible
                $script:genAITuiForceRepaint = $true
                $word = if ($script:genAITuiState.SessionPanel.Visible) { 'shown' } else { 'hidden' }
                Write-Host ("`n• Session panel " + $word + ".`n") -ForegroundColor Cyan
            } else {
                Write-Host "`n• The session panel is only available in the TUI.`n" -ForegroundColor Yellow
            }
            return
        }
```
Change it to clear focus when hiding:
```powershell
        'panel' {
            if ($script:genAITuiState -and $script:genAITuiState.SessionPanel) {
                $script:genAITuiState.SessionPanel.Visible = -not [bool]$script:genAITuiState.SessionPanel.Visible
                if (-not $script:genAITuiState.SessionPanel.Visible) { $script:genAITuiState.SessionPanel.Focused = $false }
                $script:genAITuiForceRepaint = $true
                $word = if ($script:genAITuiState.SessionPanel.Visible) { 'shown' } else { 'hidden' }
                Write-Host ("`n• Session panel " + $word + ".`n") -ForegroundColor Cyan
            } else {
                Write-Host "`n• The session panel is only available in the TUI.`n" -ForegroundColor Yellow
            }
            return
        }
```

- [ ] **Step 6: Run both files → PASS.** Lint both impl files → 0 Errors.

- [ ] **Step 7: Commit**

```bash
git add Private/Update-GenAITuiState.ps1 Public/Set-GenAISession.ps1 tests/Private.TuiState.Tests.ps1 tests/Public.Session.Tests.ps1
git commit -m "refactor: remove unreachable SessionPanelToggle; /session panel clears focus on hide

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 3: Crash-safety — harden the LastUsed sort

**Files:**
- Modify: `Private/Get-GenAISessionList.ps1`
- Test: `tests/Private.SessionList.Tests.ps1`

**Interfaces:**
- `Get-GenAISessionList [-Root <string>] -> hashtable[]` (unchanged signature). Now sorts by Pinned desc, then by a parsed `[datetime]` of `LastUsed` desc, with unparseable/missing values treated as oldest (`[datetime]::MinValue`).

- [ ] **Step 1: Add the hardening test.** Append to `tests/Private.SessionList.Tests.ps1` inside `Describe 'Get-GenAISessionList'`:

```powershell
    It 'sorts a record with a missing/garbage LastUsed to the bottom without throwing' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'H'
            Save-GenAISession -Root $root -Session (New-GenAISessionRecord -Name 'recent' -WorkingDir 'C:\a' -Model 'm' -Now '2026-06-15T00:00:00')
            $bad = New-GenAISessionRecord -Name 'broken' -WorkingDir 'C:\b' -Model 'm' -Now '2026-06-10T00:00:00'
            $bad.LastUsed = 'not-a-date'
            Save-GenAISession -Root $root -Session $bad
            $list = @(Get-GenAISessionList -Root $root)
            $list.Count | Should -Be 2
            $list[0].Name | Should -Be 'recent'    # valid date sorts above the garbage one
            $list[1].Name | Should -Be 'broken'
        }
    }
```

- [ ] **Step 2: Run → FAIL** (string sort puts 'not-a-date' above '2026-…' because 'n' > '2').

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SessionList.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Parse the sort key.** In `Private/Get-GenAISessionList.ps1`, change the final sort line:

```powershell
    @($recs | Sort-Object @{ Expression = { [bool]$_.Pinned }; Descending = $true }, @{ Expression = { [string]$_.LastUsed }; Descending = $true })
```
to:
```powershell
    $sortKey = {
        $v = [string]$_.LastUsed
        try { [datetime]::Parse($v, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) }
        catch { [datetime]::MinValue }
    }
    @($recs | Sort-Object @{ Expression = { [bool]$_.Pinned }; Descending = $true }, @{ Expression = $sortKey; Descending = $true })
```

- [ ] **Step 4: Run → PASS** (existing sort test + the new hardening test). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAISessionList.ps1 tests/Private.SessionList.Tests.ps1
git commit -m "fix: sort sessions by parsed LastUsed datetime (tolerate bad values)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 4: Crash-safety — remove the `/session new` double-save

**Files:**
- Modify: `Public/Set-GenAISession.ps1`
- Test: `tests/Public.Session.Tests.ps1`

**Interfaces:**
- `/session new <name> [path]` persists the new record exactly once (via `Switch-GenAISessionTo`), not twice.

- [ ] **Step 1: Add the single-save test.** Append to `tests/Public.Session.Tests.ps1` a new `Describe`:

```powershell
Describe 'Set-GenAISession new single-save' {
    It 'saves the new record exactly once (no redundant pre-switch save)' {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Mock Import-GenAIProjectContext { @{ Context = '' } }   # Switch reloads POWERGENAI.md; stub it
            $script:genAIActiveSession = $null                       # no current session -> Save-GenAIActiveSession no-ops
            $script:genAIChatHistory = @()
            $saves = 0
            Mock Save-GenAISession { $script:__c++ } -Verifiable
            $script:__c = 0
            Set-GenAISession -CommandInput 'new proj C:\' 6>$null
            $script:__c | Should -Be 1
        }
    }
}
```
(Note: `Save-GenAISession` is called once by `Switch-GenAISessionTo`. `Save-GenAIActiveSession` no-ops because there is no active session. If the runner's `New-GenAISessionRecord`/`Switch` path needs the dir, the mock of `Save-GenAISession` prevents real writes; `Import-GenAIProjectContext` is stubbed so the switch's POWERGENAI.md reload is inert.)

- [ ] **Step 2: Run → FAIL** (count is 2: the explicit save + the switch's save).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Session.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Remove the redundant save.** In `Public/Set-GenAISession.ps1`, the `'new'` case contains these lines:

```powershell
            $rec = New-GenAISessionRecord -Name $name -WorkingDir ((Resolve-Path -LiteralPath $path).Path) -Model $(if ($script:genAIActiveModel) { $script:genAIActiveModel } else { (Get-GenAIDefaultModel) }) -Role ([string]$(if($script:genAIActiveRole){$script:genAIActiveRole.Name})) -Provider ([string]$(if($script:genAIProvider){$script:genAIProvider.Name})) -Now $now
            Save-GenAISession -Session $rec
            Switch-GenAISessionTo -Session $rec
```
Delete the `Save-GenAISession -Session $rec` line so it reads:
```powershell
            $rec = New-GenAISessionRecord -Name $name -WorkingDir ((Resolve-Path -LiteralPath $path).Path) -Model $(if ($script:genAIActiveModel) { $script:genAIActiveModel } else { (Get-GenAIDefaultModel) }) -Role ([string]$(if($script:genAIActiveRole){$script:genAIActiveRole.Name})) -Provider ([string]$(if($script:genAIProvider){$script:genAIProvider.Name})) -Now $now
            Switch-GenAISessionTo -Session $rec   # persists the record (with refreshed LastUsed)
```

- [ ] **Step 4: Run → PASS** (the new single-save test + the existing Session tests). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Public/Set-GenAISession.ps1 tests/Public.Session.Tests.ps1
git commit -m "fix: /session new persists the record once (drop redundant save)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 5: Deprecation mechanism — `-Deprecated` flag + dropdown filter

**Files:**
- Modify: `Private/Register-GenAISlashCommand.ps1`, `Private/Get-GenAITuiAutocomplete.ps1`
- Test: `tests/Private.TuiAutocomplete.Tests.ps1` (append)

**Interfaces:**
- `Register-GenAISlashCommand -Name -Action -Description [-Type] [-Deprecated]` — registry entry now carries `Deprecated = [bool]`.
- `Get-GenAITuiAutocomplete -Buffer -CommandMeta` — excludes candidates whose `CommandMeta[name].Deprecated` is true. (The loop will pass `Deprecated` in `CommandMeta` in Task 6.)

- [ ] **Step 1: Add the dropdown-filter test.** Append to `tests/Private.TuiAutocomplete.Tests.ps1`:

```powershell
Describe 'Get-GenAITuiAutocomplete deprecated filter' {
    It 'omits deprecated commands from the candidate list' {
        InModuleScope PowerGenAI {
            $meta = @{
                save  = @{ Description = 'Save'; Type = 'Action'; Deprecated = $true }
                model = @{ Description = 'Model'; Type = 'Action' }
            }
            $r = Get-GenAITuiAutocomplete -Buffer '/' -CommandMeta $meta
            $names = @($r.Candidates | ForEach-Object { $_.Name })
            $names | Should -Not -Contain 'save'
            $names | Should -Contain 'model'
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** (`save` still appears).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiAutocomplete.Tests.ps1 -Output Detailed"`

- [ ] **Step 3a: Add the `-Deprecated` switch.** In `Private/Register-GenAISlashCommand.ps1`, change the `param` block and the registry write:

```powershell
    param (
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][scriptblock]$Action,
        [Parameter(Mandatory=$true)][string]$Description,
        [ValidateSet("Action","Prompt")][string]$Type = "Action",
        [switch]$Deprecated
    )
    # Type 'Action' executes quietly (like /clear or /models).
    # Type 'Prompt' generates a string that is injected into the AI chat stream (like /review).

    $script:GenAISlashCommands[$Name] = @{
        Action = $Action
        Description = $Description
        Type = $Type
        Deprecated = [bool]$Deprecated
    }
```

- [ ] **Step 3b: Filter deprecated in the dropdown.** In `Private/Get-GenAITuiAutocomplete.ps1`, change the names filter line:

```powershell
    $names = @($meta.Keys | Where-Object { $_.ToLower().StartsWith($partial) } | Sort-Object)
```
to:
```powershell
    $names = @($meta.Keys | Where-Object { $_.ToLower().StartsWith($partial) -and -not $meta[$_].Deprecated } | Sort-Object)
```

- [ ] **Step 4: Run → PASS.** Lint both impl files → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Register-GenAISlashCommand.ps1 Private/Get-GenAITuiAutocomplete.ps1 tests/Private.TuiAutocomplete.Tests.ps1
git commit -m "feat: -Deprecated command flag, hidden from the slash dropdown

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 6: Deprecate the six conversation commands

**Files:**
- Modify: `Public/Save-GenAIConversation.ps1`, `Public/Import-GenAIConversation.ps1`, `Public/Resume-GenAIConversation.ps1`, `Public/Search-GenAIConversation.ps1`, `Public/Rename-GenAIConversation.ps1`
- Modify: `Private/Invoke-GenAITuiLoop.ps1` (CommandMeta carries `Deprecated`; `/help` skips deprecated), `Public/Start-GenAIChat.ps1` (classic `/help` skips deprecated)
- Test: `tests/Module.Tests.ps1` (append a deprecation `Describe`)

**Interfaces:**
- Consumes: the `-Deprecated` switch (Task 5) and the registry `Deprecated` flag.
- Produces: the six commands `save`, `load`, `conversations`, `resume`, `history`, `rename` register with `-Deprecated`, print a one-line notice on use, and are hidden from both `/help` listings and the dropdown.

- [ ] **Step 1: Add the deprecation-registration test.** Append to `tests/Module.Tests.ps1`:

```powershell
Describe 'Conversation commands deprecated' {
    It 'flags the six conversation commands as deprecated in the registry' {
        InModuleScope PowerGenAI {
            foreach ($n in 'save','load','conversations','resume','history','rename') {
                $script:GenAISlashCommands[$n].Deprecated | Should -BeTrue -Because "$n should be deprecated"
            }
        }
    }
    It 'keeps session and core commands non-deprecated' {
        InModuleScope PowerGenAI {
            [bool]$script:GenAISlashCommands['session'].Deprecated | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** (the flags are absent/false).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Module.Tests.ps1 -Output Detailed"`

- [ ] **Step 3a: Mark each command `-Deprecated` and add a notice.** For each file, add `-Deprecated` to its `Register-GenAISlashCommand` call and a `Write-Host` notice as the FIRST line inside that command's `-Action` block. Exact edits:

`Public/Save-GenAIConversation.ps1` (registration currently `-Name 'save' ... -Type 'Action' -Action {`):
```powershell
Register-GenAISlashCommand -Name 'save' -Description 'Save the current conversation (e.g. /save mychat)' -Type 'Action' -Deprecated -Action {
    param($CommandInput)
    Write-Host "`n• /save is deprecated - use /session new <name>; sessions persist automatically.`n" -ForegroundColor Yellow
    Save-GenAIConversation -Name $CommandInput
}
```
(Match the file's existing action body — keep whatever it currently calls; only ADD `-Deprecated` and the `Write-Host` line as the first statement in the block. Read the file first to preserve the exact existing action.)

`Public/Import-GenAIConversation.ps1` — TWO registrations (`load` and `conversations`). Add `-Deprecated` to both and a notice in each:
- `load` notice: `"`n• /load is deprecated - use /session switch <name>.`n"`
- `conversations` notice: `"`n• /conversations is deprecated - use /session list.`n"`

`Public/Resume-GenAIConversation.ps1` (`resume`): `-Deprecated`, notice `"`n• /resume is deprecated - use /session list (then /session switch <name>).`n"`

`Public/Search-GenAIConversation.ps1` (`history`): `-Deprecated`, notice `"`n• /history is deprecated - sessions are the primary store; see /session list.`n"`

`Public/Rename-GenAIConversation.ps1` (`rename`): `-Deprecated`, notice `"`n• /rename is deprecated - use /session rename [old] <new>.`n"`

For EACH, the `Write-Host ... -ForegroundColor Yellow` line is the first statement inside the `-Action { param($CommandInput) ... }` block, BEFORE the existing call. Preserve each block's existing body verbatim otherwise.

- [ ] **Step 3b: Filter deprecated from the TUI `/help` and pass it in CommandMeta.** In `Private/Invoke-GenAITuiLoop.ps1`:

In the `/help` listing loop (the `foreach ($key in ($script:GenAISlashCommands.Keys | Sort-Object))` block), add a skip as the first line of the loop body:
```powershell
                                foreach ($key in ($script:GenAISlashCommands.Keys | Sort-Object)) {
                                    $info = $script:GenAISlashCommands[$key]
                                    if ($info.Deprecated) { continue }
                                    $tag = if ($info.Type -eq 'Prompt') { '[AI]' } else { '[cmd]' }
                                    Add-GenAITuiLine -State $state -Text ('  /' + $key.PadRight(16) + ' ' + $info.Description + ' ' + $tag) -Color 'text'
                                }
```
In the CommandMeta build (the `foreach ($k in $script:GenAISlashCommands.Keys)` near the event-context construction), add `Deprecated`:
```powershell
                $cmdMeta[[string]$k] = @{ Description = [string]$info.Description; Type = [string]$info.Type; Deprecated = [bool]$info.Deprecated }
```

- [ ] **Step 3c: Filter deprecated from the classic `/help`.** In `Public/Start-GenAIChat.ps1`, the classic help loop:
```powershell
                foreach ($key in $script:GenAISlashCommands.Keys | Sort-Object) {
                    $info = $script:GenAISlashCommands[$key]
                    $tag  = if ($info.Type -eq "Prompt") { "[AI]" } else { "[cmd]" }
                    Write-Host ("  /$key".PadRight(17) + ": " + $info.Description + " " + $tag) -ForegroundColor Gray
                }
```
becomes:
```powershell
                foreach ($key in $script:GenAISlashCommands.Keys | Sort-Object) {
                    $info = $script:GenAISlashCommands[$key]
                    if ($info.Deprecated) { continue }
                    $tag  = if ($info.Type -eq "Prompt") { "[AI]" } else { "[cmd]" }
                    Write-Host ("  /$key".PadRight(17) + ": " + $info.Description + " " + $tag) -ForegroundColor Gray
                }
```

- [ ] **Step 4: Run the deprecation test + the full suite.**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Module.Tests.ps1 -Output Detailed"` → PASS.
Run the full suite to confirm nothing else broke:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed.
Lint each modified file → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Public/Save-GenAIConversation.ps1 Public/Import-GenAIConversation.ps1 Public/Resume-GenAIConversation.ps1 Public/Search-GenAIConversation.ps1 Public/Rename-GenAIConversation.ps1 Private/Invoke-GenAITuiLoop.ps1 Public/Start-GenAIChat.ps1 tests/Module.Tests.ps1
git commit -m "feat: deprecate conversation commands (notice + hidden from help/dropdown)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 7: Launch picker — pure render + reducer

**Files:**
- Create: `Private/Format-GenAISessionPicker.ps1` (holds `Format-GenAISessionPicker` and `Step-GenAISessionPicker`)
- Test: `tests/Private.SessionPicker.Tests.ps1`

**Interfaces:**
- Produces:
  - `Format-GenAISessionPicker -Items <array> -Selected <int> -Mode <string> -NameInput <string> -Now <datetime> -> string[]` — pure render. `Items` = `@{ Name; WorkingDir; Pinned; LastUsed; Active }`. In `list` mode: a title row, one row per item (`> ` cursor on `Selected`, `*` active marker, name, working dir, relative time from `-Now`), a final `+ New session…` row (cursor when `Selected == Items.Count`), and a footer hint. In `name` mode: a title + `New session name: <NameInput>`.
  - `Step-GenAISessionPicker -State <hashtable> -Key <hashtable> -> @{ State; Result }` — pure reducer. `State = @{ Items; Selected; Mode; NameInput }`. `Key = @{ Vk = <int>; Char = <string> }`. `Result` is `$null` until an action commits: `@{ Action='resume'; Name }`, `@{ Action='new'; Name }`, or `@{ Action='quit' }`.

- [ ] **Step 1: Write the failing tests.**

```powershell
# tests/Private.SessionPicker.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAISessionPicker' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:items = @(
                @{ Name = 'acme'; WorkingDir = 'C:\work\acme'; Pinned = $true;  LastUsed = '2026-06-19T16:00:00'; Active = $true },
                @{ Name = 'lab';  WorkingDir = 'C:\labs';      Pinned = $false; LastUsed = '2026-06-18T12:00:00'; Active = $false }
            )
            $script:now = [datetime]::Parse('2026-06-19T18:00:00')
        }
    }
    It 'renders a title, both session names, the New row, and a footer hint' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            $joined = $rows -join "`n"
            $joined | Should -Match 'acme'
            $joined | Should -Match 'lab'
            $joined | Should -Match 'New session'
            $joined | Should -Match '\[Enter\]'
        }
    }
    It 'marks the cursor row and the active session' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            ($rows | Where-Object { $_ -match '^> ' }).Count | Should -Be 1   # exactly one cursor row
            ($rows | Where-Object { $_ -match '\*' }).Count  | Should -BeGreaterThan 0   # active marker present
        }
    }
    It 'shows a relative last-used time' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            ($rows -join "`n") | Should -Match '2h ago'
        }
    }
    It 'renders the name-entry prompt in name mode' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 2 -Mode 'name' -NameInput 'proj' -Now $script:now)
            ($rows -join "`n") | Should -Match 'New session name: proj'
        }
    }
    It 'still shows the New row when there are no sessions' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items @() -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            ($rows -join "`n") | Should -Match 'New session'
        }
    }
}
Describe 'Step-GenAISessionPicker' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{ Items = @(@{ Name='a' }, @{ Name='b' }); Selected = 0; Mode = 'list'; NameInput = '' }
        }
    }
    It 'moves the selection down and clamps at the New entry (index = count)' {
        InModuleScope PowerGenAI {
            $s1 = (Step-GenAISessionPicker -State $script:st -Key @{ Vk=40; Char='' }).State    # ->1
            $s2 = (Step-GenAISessionPicker -State $s1 -Key @{ Vk=40; Char='' }).State            # ->2 (New)
            $s3 = (Step-GenAISessionPicker -State $s2 -Key @{ Vk=40; Char='' }).State            # clamp at 2
            $s2.Selected | Should -Be 2
            $s3.Selected | Should -Be 2
        }
    }
    It 'moves up and clamps at 0' {
        InModuleScope PowerGenAI {
            $s = (Step-GenAISessionPicker -State $script:st -Key @{ Vk=38; Char='' }).State
            $s.Selected | Should -Be 0
        }
    }
    It 'Enter on a session returns a resume result' {
        InModuleScope PowerGenAI {
            $r = Step-GenAISessionPicker -State $script:st -Key @{ Vk=13; Char='' }
            $r.Result.Action | Should -Be 'resume'
            $r.Result.Name | Should -Be 'a'
        }
    }
    It 'Enter on the New entry switches to name mode (no result yet)' {
        InModuleScope PowerGenAI {
            $script:st.Selected = 2
            $r = Step-GenAISessionPicker -State $script:st -Key @{ Vk=13; Char='' }
            $r.Result | Should -BeNullOrEmpty
            $r.State.Mode | Should -Be 'name'
        }
    }
    It 'n enters name mode from the list' {
        InModuleScope PowerGenAI {
            $r = Step-GenAISessionPicker -State $script:st -Key @{ Vk=78; Char='n' }
            $r.State.Mode | Should -Be 'name'
        }
    }
    It 'typing and backspace edit the name buffer; Enter commits a new result' {
        InModuleScope PowerGenAI {
            $st = @{ Items = @(@{ Name='a' }); Selected = 1; Mode = 'name'; NameInput = '' }
            $st = (Step-GenAISessionPicker -State $st -Key @{ Vk=80; Char='p' }).State
            $st = (Step-GenAISessionPicker -State $st -Key @{ Vk=88; Char='x' }).State
            $st.NameInput | Should -Be 'px'
            $st = (Step-GenAISessionPicker -State $st -Key @{ Vk=8; Char='' }).State
            $st.NameInput | Should -Be 'p'
            $r = Step-GenAISessionPicker -State $st -Key @{ Vk=13; Char='' }
            $r.Result.Action | Should -Be 'new'
            $r.Result.Name | Should -Be 'p'
        }
    }
    It 'Esc in name mode returns to the list without a result' {
        InModuleScope PowerGenAI {
            $st = @{ Items = @(@{ Name='a' }); Selected = 1; Mode = 'name'; NameInput = 'zz' }
            $r = Step-GenAISessionPicker -State $st -Key @{ Vk=27; Char='' }
            $r.Result | Should -BeNullOrEmpty
            $r.State.Mode | Should -Be 'list'
        }
    }
    It 'q (and Esc) in list mode quits' {
        InModuleScope PowerGenAI {
            (Step-GenAISessionPicker -State $script:st -Key @{ Vk=81; Char='q' }).Result.Action | Should -Be 'quit'
            (Step-GenAISessionPicker -State $script:st -Key @{ Vk=27; Char='' }).Result.Action | Should -Be 'quit'
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** ("term 'Format-GenAISessionPicker' is not recognized").

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SessionPicker.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Implement both pure helpers.**

```powershell
# Private/Format-GenAISessionPicker.ps1
function Format-GenAISessionPicker {
    <#
    .SYNOPSIS
        Renders the launch-time session picker to plain text rows (the thin shell prints them).
    .DESCRIPTION
        Pure. In 'list' mode: a title, one row per session ('> ' cursor on Selected, '*' active
        marker, name, working dir, relative last-used computed from -Now), a trailing '+ New session…'
        row (cursor when Selected == Items.Count), and a footer hint. In 'name' mode: a title and the
        name-entry line 'New session name: <NameInput>'. Relative time is derived from -Now so the
        function stays pure (no Get-Date).
    .PARAMETER Items
        Array of @{ Name; WorkingDir; Pinned; LastUsed; Active }.
    .PARAMETER Selected
        Cursor index over 0..Items.Count (the last index is the New entry).
    .PARAMETER Mode
        'list' or 'name'.
    .PARAMETER NameInput
        The in-progress new-session name (name mode).
    .PARAMETER Now
        Current time, used to render relative last-used strings.
    .EXAMPLE
        Format-GenAISessionPicker -Items $items -Selected 0 -Mode 'list' -NameInput '' -Now (Get-Date)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $Items,
        [int]$Selected = 0,
        [string]$Mode = 'list',
        [string]$NameInput = '',
        [datetime]$Now = [datetime]::MinValue
    )

    $rel = {
        param([string]$iso)
        $dt = [datetime]::MinValue
        try { $dt = [datetime]::Parse($iso, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } catch { return '' }
        $span = $Now - $dt
        if ($span.TotalSeconds -lt 60) { return 'just now' }
        if ($span.TotalMinutes -lt 60) { return ([int]$span.TotalMinutes).ToString() + 'm ago' }
        if ($span.TotalHours -lt 24) { return ([int]$span.TotalHours).ToString() + 'h ago' }
        return ([int]$span.TotalDays).ToString() + 'd ago'
    }

    $rows = [System.Collections.Generic.List[string]]::new()
    $items = @($Items)

    if ($Mode -eq 'name') {
        $rows.Add('  Name your new session:')
        $rows.Add('')
        $rows.Add('  New session name: ' + $NameInput)
        $rows.Add('')
        $rows.Add('  [Enter] create   [Esc] back')
        return $rows.ToArray()
    }

    $rows.Add('  Resume a session:')
    $rows.Add('')
    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]
        $cursor = if ($i -eq $Selected) { '> ' } else { '  ' }
        $active = if ([bool]$it.Active) { '*' } else { ' ' }
        $when = & $rel ([string]$it.LastUsed)
        $rows.Add($cursor + $active + ' ' + [string]$it.Name + '   ' + [string]$it.WorkingDir + '   ' + $when)
    }
    $newCursor = if ($Selected -ge $items.Count) { '> ' } else { '  ' }
    $rows.Add($newCursor + '  + New session…')
    $rows.Add('')
    $rows.Add('  [Enter] resume   [↑↓] pick   [n] new   [q] quit')
    return $rows.ToArray()
}

function Step-GenAISessionPicker {
    <#
    .SYNOPSIS
        Pure reducer for the launch-time session picker.
    .DESCRIPTION
        Given the picker State (@{ Items; Selected; Mode; NameInput }) and a Key (@{ Vk; Char }),
        returns @{ State; Result }. Result is $null until an action commits:
        @{ Action='resume'; Name }, @{ Action='new'; Name }, or @{ Action='quit' }. In 'list' mode
        Up/Down move the cursor over 0..Items.Count (last = New), Enter resumes a session or opens
        name entry on New, 'n' opens name entry, 'q'/Esc quit. In 'name' mode printable chars and
        Backspace edit NameInput, Enter (non-empty) commits a new session, Esc returns to the list.
    .PARAMETER State
        The picker state hashtable.
    .PARAMETER Key
        @{ Vk = <int virtual key>; Char = <string> }.
    .EXAMPLE
        Step-GenAISessionPicker -State $st -Key @{ Vk = 40; Char = '' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [Parameter(Mandatory = $true)][hashtable]$Key
    )

    $vk = [int]$Key.Vk
    $ch = [string]$Key.Char
    $items = @($State.Items)
    $n = $items.Count
    $result = $null

    if ([string]$State.Mode -eq 'name') {
        if ($vk -eq 13) {                                   # Enter
            $name = ([string]$State.NameInput).Trim()
            if (-not [string]::IsNullOrEmpty($name)) { $result = @{ Action = 'new'; Name = $name } }
        } elseif ($vk -eq 27) {                             # Esc -> back to list
            $State.Mode = 'list'; $State.NameInput = ''
        } elseif ($vk -eq 8) {                              # Backspace
            $s = [string]$State.NameInput
            if ($s.Length -gt 0) { $State.NameInput = $s.Substring(0, $s.Length - 1) }
        } elseif ($ch.Length -ge 1 -and [int][char]$ch[0] -ge 32) {
            $State.NameInput = [string]$State.NameInput + $ch[0]
        }
        return @{ State = $State; Result = $result }
    }

    # list mode
    switch ($vk) {
        38 { $State.Selected = [Math]::Max(0, [int]$State.Selected - 1) }              # Up
        40 { $State.Selected = [Math]::Min($n, [int]$State.Selected + 1) }             # Down (n = New)
        13 {                                                                          # Enter
            if ([int]$State.Selected -lt $n) { $result = @{ Action = 'resume'; Name = [string]$items[[int]$State.Selected].Name } }
            else { $State.Mode = 'name'; $State.NameInput = '' }
        }
        27 { $result = @{ Action = 'quit' } }                                          # Esc
        default {
            if ($ch -in @('n', 'N')) { $State.Mode = 'name'; $State.NameInput = '' }
            elseif ($ch -in @('q', 'Q')) { $result = @{ Action = 'quit' } }
        }
    }
    return @{ State = $State; Result = $result }
}
```

- [ ] **Step 4: Run → PASS** (all picker tests). Lint the impl file → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAISessionPicker.ps1 tests/Private.SessionPicker.Tests.ps1
git commit -m "feat: pure launch session-picker render + reducer

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 8: Launch picker — shell + startup wiring

**Files:**
- Create: `Private/Show-GenAISessionPicker.ps1`
- Modify: `Public/Start-GenAIChat.ps1`

**Interfaces:**
- Consumes: `Format-GenAISessionPicker`/`Step-GenAISessionPicker` (Task 7), `Get-GenAITuiSessionItems` (existing), `Get-GenAISessionList`, `Switch-GenAISessionTo`, `Import-GenAISession`, `New-GenAISessionRecord`, `Save-GenAISession`.
- Produces: `Show-GenAISessionPicker -> @{ Action='resume'; Name } | @{ Action='new'; Name } | @{ Action='quit' }`. Startup shows it when `$useTui -and -not $env:POWERGENAI_NO_PICKER -and sessions ≥ 1`.

This is thin interactive/startup glue — no new Pester test (the pure core is covered by Task 7). Gate: the existing `Start-GenAIChat` tests run with `useTui=$false` (no real console), so they never reach the picker; verify the full suite stays green.

- [ ] **Step 1: Write the shell.**

```powershell
# Private/Show-GenAISessionPicker.ps1
function Show-GenAISessionPicker {
    <#
    .SYNOPSIS
        Interactive launch-time session picker (thin shell over the pure render/reducer).
    .DESCRIPTION
        Builds the item list from Get-GenAITuiSessionItems, then loops reading keys with
        [Console]::ReadKey and feeding them to Step-GenAISessionPicker, reprinting via
        Format-GenAISessionPicker until a result commits. Returns @{ Action='resume'; Name } |
        @{ Action='new'; Name } | @{ Action='quit' }. CI-untested (requires a real console).
    .EXAMPLE
        $choice = Show-GenAISessionPicker
    .NOTES
        PowerShell 7.6+. Private (not exported). Thin native shell.
    #>
    [CmdletBinding()]
    param()

    $items = @(Get-GenAITuiSessionItems | ForEach-Object {
        @{ Name = $_.Name; WorkingDir = $_.WorkingDir; Pinned = $_.Pinned; Active = $_.Active; LastUsed = $_.LastUsed }
    })
    # Get-GenAITuiSessionItems omits LastUsed; pull it from the registry records for relative time.
    $byName = @{}
    foreach ($r in @(Get-GenAISessionList)) { $byName[[string]$r.Name] = [string]$r.LastUsed }
    foreach ($it in $items) { $it.LastUsed = [string]$byName[[string]$it.Name] }

    $state = @{ Items = $items; Selected = 0; Mode = 'list'; NameInput = '' }
    # Preselect the active (most-recent) session.
    for ($i = 0; $i -lt $items.Count; $i++) { if ([bool]$items[$i].Active) { $state.Selected = $i; break } }

    $prev = -1
    while ($true) {
        $now = Get-Date
        $rows = @(Format-GenAISessionPicker -Items $state.Items -Selected $state.Selected -Mode $state.Mode -NameInput $state.NameInput -Now $now)
        [Console]::Clear()
        foreach ($row in $rows) { Write-Host $row }
        $k = [Console]::ReadKey($true)
        $r = Step-GenAISessionPicker -State $state -Key @{ Vk = [int]$k.Key.value__; Char = [string]$k.KeyChar }
        $state = $r.State
        if ($r.Result) { [Console]::Clear(); return $r.Result }
    }
}
```

- [ ] **Step 2: Wire the picker into startup.** In `Public/Start-GenAIChat.ps1`, REPLACE the session-activation block (the `# Activate a session: …` block, currently):

```powershell
    # Activate a session: resume the most-recently-used, or create a 'default' bound to the launch cwd.
    $script:genAIActiveSession = $null
    $sessList = @(Get-GenAISessionList)
    if ($sessList.Count -gt 0) {
        Switch-GenAISessionTo -Session $sessList[0]
    } else {
        $now = (Get-Date).ToString('o')
        $def = New-GenAISessionRecord -Name 'default' -WorkingDir (Get-Location).Path -Model $Model -Now $now
        Save-GenAISession -Session $def
        Switch-GenAISessionTo -Session $def
    }
```
with:
```powershell
    # Activate a session. With a real TUI console and >=1 session, show the launch picker
    # (resume / new / quit), most-recent preselected; otherwise resume the most-recent or create a
    # 'default'. POWERGENAI_NO_PICKER forces silent auto-resume. Headless already returned above.
    $script:genAIActiveSession = $null
    $sessList = @(Get-GenAISessionList)
    $showPicker = ($useTui -and [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
    if ($showPicker) {
        $choice = Show-GenAISessionPicker
        switch ([string]$choice.Action) {
            'resume' {
                $target = Import-GenAISession -Name ([string]$choice.Name)
                if ($target) { Switch-GenAISessionTo -Session $target } else { Switch-GenAISessionTo -Session $sessList[0] }
            }
            'new' {
                $now = (Get-Date).ToString('o')
                $rec = New-GenAISessionRecord -Name ([string]$choice.Name) -WorkingDir (Get-Location).Path -Model $Model -Now $now
                Switch-GenAISessionTo -Session $rec
            }
            default { Write-Host "`nGoodbye!`n" -ForegroundColor DarkGray; return }   # quit before the loop
        }
    } elseif ($sessList.Count -gt 0) {
        Switch-GenAISessionTo -Session $sessList[0]
    } else {
        $now = (Get-Date).ToString('o')
        $def = New-GenAISessionRecord -Name 'default' -WorkingDir (Get-Location).Path -Model $Model -Now $now
        Switch-GenAISessionTo -Session $def
    }
```
(Note: the `new`/`default` records are persisted by `Switch-GenAISessionTo`, so no separate `Save-GenAISession` is needed — consistent with Task 4.)

- [ ] **Step 3: Verify the module loads and the full suite stays green.**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → prints `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"` → 0 failed (these run with `useTui=$false`, so the picker is bypassed).
Run the full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed.
Lint both files → 0 Errors.

If any `Start-GenAIChat` test DOES reach the picker (i.e. `useTui` is true in that test), add `Mock Show-GenAISessionPicker { @{ Action = 'resume'; Name = '<an existing test session>' } }` to that test's setup so it stays deterministic, and note it in the report.

- [ ] **Step 4: Commit**

```bash
git add Private/Show-GenAISessionPicker.ps1 Public/Start-GenAIChat.ps1
git commit -m "feat: launch-time session picker shell + startup wiring

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 9: Crash-safety — per-turn session save

**Files:**
- Modify: `Private/Invoke-GenAITuiLoop.ps1`, `Public/Start-GenAIChat.ps1`

**Interfaces:**
- Consumes: `Save-GenAIActiveSession` (existing; no-ops when no active session).
- Produces: the active session is persisted after every completed AI turn (TUI plain-message turn, TUI Prompt-command turn, and the classic loop turn), so a crash loses at most the in-flight turn.

This is glue over the already-tested `Save-GenAIActiveSession`; no new Pester test. Verify via module load + full suite.

- [ ] **Step 1: Save after the TUI plain-message turn.** In `Private/Invoke-GenAITuiLoop.ps1`, the plain-message turn ends with the header bookkeeping:

```powershell
                            $state.Header.LastTurnSeconds = ((Get-Date) - $turnStart).TotalSeconds
                            $state.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
                            if ($script:genAILastUsage -and $script:genAILastUsage.total_tokens) {
                                $state.Header.Tokens = [int]$state.Header.Tokens + [int]$script:genAILastUsage.total_tokens
                            }
                        }
```
Add a save right after the `if (… total_tokens …) { … }`, before that block's closing brace:
```powershell
                            $state.Header.LastTurnSeconds = ((Get-Date) - $turnStart).TotalSeconds
                            $state.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
                            if ($script:genAILastUsage -and $script:genAILastUsage.total_tokens) {
                                $state.Header.Tokens = [int]$state.Header.Tokens + [int]$script:genAILastUsage.total_tokens
                            }
                            Save-GenAIActiveSession   # crash-safety: persist after each turn
                        }
```

- [ ] **Step 2: Save after the TUI Prompt-command turn.** In the same file, the Prompt-command turn has the SAME three-line header bookkeeping inside the `elseif ($cmdInfo.Type -eq 'Prompt')` branch. Add the identical `Save-GenAIActiveSession` line right after its `if (… total_tokens …) { … }` block (immediately before that block's closing brace), so the Prompt-command turn is also persisted.

(Read the file to place each one correctly — there are two such header-bookkeeping blocks; add the save to BOTH.)

- [ ] **Step 3: Save after the classic loop turn.** In `Public/Start-GenAIChat.ps1`, the classic AI turn ends with:

```powershell
        if ($null -ne $aiText -and $script:genAIShowTokens) {
            $usageLine = Format-GenAITokenUsage -Usage $script:genAILastUsage
            if ($usageLine) { Write-Host ("  " + $usageLine) -ForegroundColor DarkGray }
        }
    }
```
Add a save after the token-usage block, before the `while` loop's closing brace:
```powershell
        if ($null -ne $aiText -and $script:genAIShowTokens) {
            $usageLine = Format-GenAITokenUsage -Usage $script:genAILastUsage
            if ($usageLine) { Write-Host ("  " + $usageLine) -ForegroundColor DarkGray }
        }
        Save-GenAIActiveSession   # crash-safety: persist after each turn
    }
```

- [ ] **Step 4: Verify.**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run the full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed. (The classic `Start-GenAIChat` tests already drive AI turns; confirm they still pass — `Save-GenAIActiveSession` no-ops when the mocked session path has an active record and writes to TestDrive otherwise.)
Lint both files → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Invoke-GenAITuiLoop.ps1 Public/Start-GenAIChat.ps1
git commit -m "feat: persist the active session after every turn (crash-safety)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

## Self-Review

**1. Spec coverage:**
- Launch picker (always when ≥1 session, recent preselected, name-entry for New, env/headless/0-session bypass) → Tasks 7 (pure), 8 (shell + wiring). ✅
- Conversation deprecation (flag + notice + hidden from help/dropdown, still runnable, store untouched) → Tasks 5 (mechanism), 6 (apply to the six commands + both help listings + CommandMeta). ✅
- Crash-safety (per-turn save) → Task 9. Sort hardening → Task 3. `new` double-save → Task 4. ✅
- B cleanups: M1 + M2 → Task 1; m-a → Task 2. ✅
- Deploy boundary respected (Private + Public + startup wiring; no network/exec). ✅
- Testing: pure helpers unit-tested (Tasks 1,2,3,5,7), command behaviors tested (Tasks 2,4,6); shells/wiring/per-turn save are glue verified by full suite (Tasks 8,9). ✅

**2. Placeholder scan:** No TBD/TODO/vague steps; every code step has complete code. The few "read the file to place correctly" notes accompany exact before/after anchors. ✅

**3. Type consistency:**
- Picker `State = @{ Items; Selected; Mode; NameInput }` and `Key = @{ Vk; Char }` and `Result = @{ Action; Name }` are spelled identically in Task 7 (definition), its tests, and Task 8 (shell builds State, reads Result.Action/.Name). ✅
- `Format-GenAISessionPicker` params (`-Items -Selected -Mode -NameInput -Now`) match between Task 7 impl/tests and Task 8's call. ✅
- `Show-GenAISessionPicker` returns `@{ Action; Name }`; Task 8 wiring switches on `$choice.Action` and reads `$choice.Name`. ✅
- `Deprecated` flag: set by `Register-GenAISlashCommand` (Task 5), read by `Get-GenAITuiAutocomplete` (Task 5), the loop CommandMeta + `/help` (Task 6), classic `/help` (Task 6), and asserted in Task 6's registry test. Consistent key name `Deprecated`. ✅
- `Get-GenAITuiContentWidth` signature unchanged (Task 1); `Get-GenAISessionList` signature unchanged (Task 3). ✅
- Vk codes in picker tests/impl: Up=38, Down=40, Enter=13, Esc=27, Backspace=8, n=78, q=81, printable via Char. Consistent. ✅

# Session Core (Workspaces, Sub-project A) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. **Dispatch every subagent with model: opus (Opus 4.8).**

**Goal:** Persistent, switchable sessions/workspaces — each a named record (conversation + settings + a user-chosen working directory) in a central `%APPDATA%\PowerGenAI\Sessions` registry, driven by `/session` and applied to `!`/`/run`/`/export`/`/attach`/`POWERGENAI.md` without mutating the host shell cwd.

**Architecture:** Pure record helpers (build/snapshot/sanitize) + IO helpers (save/import/list over the registry) underneath a `/session` command (list/new/switch/rename/rm/pin) and thin wiring: `Invoke-GenAINativeCommand -WorkingDirectory` (Push/Pop), `Start-GenAIChat` startup activation, the TUI/classic dispatch passing the session dir, and `/export`/`/attach` resolving against it.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Spec: `docs/superpowers/specs/2026-06-18-session-core-design.md`.

## Global Constraints

- **PowerShell 7.6+ only.** Pure helpers: no network, no host I/O. IO helpers touch only the sessions registry (and accept a `-Root` for TestDrive).
- **Session record shape (exact):** `@{ Name; WorkingDir; Created; LastUsed; Pinned; Model; Role; Provider; Messages=@(@{role;content},...) }`. `Messages` is the full history (standing-context system turns included). No separate context field.
- **Registry:** `%APPDATA%\PowerGenAI\Sessions\<safe-name>\session.json` (USERPROFILE→TEMP fallback for the base), mirroring `Get-GenAIConversationPath`.
- **Internal session cwd:** never `Set-Location` the host shell persistently; run in the session dir via `Push-Location`/`Pop-Location` in a `finally`.
- **Sort order for the list:** `Pinned` desc, then `LastUsed` desc.
- **Additive:** do NOT modify `/save`/`/load`/`/conversations`/`/resume` or the `conversations\` store.
- **`/buildfeature` is out of scope** (stays module-level).
- **Tests:** Pester 5, `InModuleScope PowerGenAI`, no network/host; IO via Pester `$TestDrive` and the `-Root` params. One file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. Full suite: `pwsh -NoProfile -File ./build.ps1 -Task Test`.
- **Lint:** `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./<path> -Settings ./PSScriptAnalyzerSettings.psd1"` — 0 Errors.
- **Commits:** one per task; `git add` BOTH impl and test files (verify `git show --stat HEAD`); message ends with `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>` (include `(1M context)` verbatim).

---

### Task 1: `Get-GenAISessionPath` + `ConvertTo-GenAISessionSafeName`

**Files:** Create `Private/Get-GenAISessionPath.ps1`, `Private/ConvertTo-GenAISessionSafeName.ps1` ; Test `tests/Private.SessionPath.Tests.ps1`

**Interfaces (later tasks depend on):**
- `Get-GenAISessionPath -> <string>` — the registry dir `%APPDATA%\PowerGenAI\Sessions`.
- `ConvertTo-GenAISessionSafeName -Name <string> -> <string>` — folder-safe name (lowercased illegal chars → `-`, collapsed, trimmed; empty → `session`).

- [ ] **Step 1: failing test**
```powershell
# tests/Private.SessionPath.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAISessionPath' {
    It 'ends with PowerGenAI\Sessions' {
        InModuleScope PowerGenAI { (Get-GenAISessionPath) | Should -Match 'PowerGenAI[\\/]Sessions$' }
    }
}
Describe 'ConvertTo-GenAISessionSafeName' {
    It 'keeps a clean name' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name 'my-proj_1' | Should -Be 'my-proj_1' }
    }
    It 'replaces illegal path characters' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name 'a/b:c*d' | Should -Be 'a-b-c-d' }
    }
    It 'collapses runs and trims dashes' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name '  hello   world  ' | Should -Be 'hello-world' }
    }
    It 'falls back to session for an empty result' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name '***' | Should -Be 'session' }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: implement**
```powershell
# Private/Get-GenAISessionPath.ps1
function Get-GenAISessionPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where session records live.
    .DESCRIPTION
        Resolves to %APPDATA%\PowerGenAI\Sessions (falling back to %USERPROFILE% then %TEMP% if
        APPDATA is unset). Runtime user data, like the conversations dir - not shipped state.
    .EXAMPLE
        $dir = Get-GenAISessionPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    $base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
    return (Join-Path $base 'PowerGenAI\Sessions')
}
```
```powershell
# Private/ConvertTo-GenAISessionSafeName.ps1
function ConvertTo-GenAISessionSafeName {
    <#
    .SYNOPSIS
        Sanitizes a session display name into a folder-safe name.
    .DESCRIPTION
        Pure. Replaces any character that is not a letter, digit, dash, or underscore with a dash,
        collapses runs of dashes, trims leading/trailing dashes; an empty result becomes 'session'.
    .PARAMETER Name
        The display name to sanitize.
    .EXAMPLE
        ConvertTo-GenAISessionSafeName -Name 'a/b:c'   # -> 'a-b-c'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Name = '')
    $s = ([string]$Name).Trim()
    $s = ($s -replace '[^A-Za-z0-9_-]', '-')
    $s = ($s -replace '-{2,}', '-').Trim('-')
    if ([string]::IsNullOrEmpty($s)) { return 'session' }
    return $s
}
```
- [ ] **Step 4: run → PASS; lint.**
- [ ] **Step 5: commit** (`feat: session registry path + safe-name sanitizer` + trailer; both impl files + test).

---

### Task 2: `New-GenAISessionRecord` + `Set-GenAISessionState` (pure)

**Files:** Create `Private/New-GenAISessionRecord.ps1`, `Private/Set-GenAISessionState.ps1` ; Test `tests/Private.SessionRecord.Tests.ps1`

**Interfaces:**
- `New-GenAISessionRecord -Name <string> -WorkingDir <string> -Model <string> [-Role <string>] [-Provider <string>] -Now <string> -> <record>` (empty `Messages`, `Pinned=$false`, `Created`=`LastUsed`=`Now`).
- `Set-GenAISessionState -Session <hashtable> -Messages <object[]> -Model <string> [-Role <string>] [-Provider <string>] -Now <string> -> <record>` — returns a COPY of `Session` with those fields + `LastUsed=Now` updated (pure; does not mutate input).

- [ ] **Step 1: failing test**
```powershell
# tests/Private.SessionRecord.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'New-GenAISessionRecord' {
    It 'builds a fresh record' {
        InModuleScope PowerGenAI {
            $r = New-GenAISessionRecord -Name 'demo' -WorkingDir 'C:\work' -Model 'm' -Now '2026-06-18T00:00:00'
            $r.Name | Should -Be 'demo'; $r.WorkingDir | Should -Be 'C:\work'; $r.Model | Should -Be 'm'
            $r.Pinned | Should -BeFalse; $r.Created | Should -Be '2026-06-18T00:00:00'; $r.LastUsed | Should -Be '2026-06-18T00:00:00'
            @($r.Messages).Count | Should -Be 0
        }
    }
}
Describe 'Set-GenAISessionState' {
    It 'updates messages/model/role/provider and LastUsed without mutating the input' {
        InModuleScope PowerGenAI {
            $base = New-GenAISessionRecord -Name 'demo' -WorkingDir 'C:\work' -Model 'm' -Now '2026-06-18T00:00:00'
            $msgs = @(@{ role='user'; content='hi' }, @{ role='assistant'; content='yo' })
            $u = Set-GenAISessionState -Session $base -Messages $msgs -Model 'm2' -Role 'ps-engineer' -Provider 'ollama' -Now '2026-06-18T01:00:00'
            $u.Model | Should -Be 'm2'; $u.Role | Should -Be 'ps-engineer'; $u.Provider | Should -Be 'ollama'
            $u.LastUsed | Should -Be '2026-06-18T01:00:00'; @($u.Messages).Count | Should -Be 2
            @($base.Messages).Count | Should -Be 0   # input not mutated
            $base.Model | Should -Be 'm'
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: implement**
```powershell
# Private/New-GenAISessionRecord.ps1
function New-GenAISessionRecord {
    <#
    .SYNOPSIS
        Builds a fresh session record (empty conversation).
    .DESCRIPTION
        Pure. Returns @{ Name; WorkingDir; Created; LastUsed; Pinned=$false; Model; Role; Provider;
        Messages=@() }. Timestamps are taken from -Now (callers pass Get-Date so the helper stays pure).
    .PARAMETER Name
        Display name.
    .PARAMETER WorkingDir
        Bound working directory (a real path).
    .PARAMETER Model
        Active model id.
    .PARAMETER Role
        Active role name (optional).
    .PARAMETER Provider
        Active provider name (optional).
    .PARAMETER Now
        ISO-8601 timestamp for Created/LastUsed.
    .EXAMPLE
        New-GenAISessionRecord -Name 'demo' -WorkingDir 'C:\work' -Model (Get-GenAIDefaultModel) -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [string]$Model = '',
        [string]$Role = '',
        [string]$Provider = '',
        [Parameter(Mandatory = $true)][string]$Now
    )
    @{
        Name = $Name; WorkingDir = $WorkingDir; Created = $Now; LastUsed = $Now; Pinned = $false
        Model = $Model; Role = $Role; Provider = $Provider; Messages = @()
    }
}
```
```powershell
# Private/Set-GenAISessionState.ps1
function Set-GenAISessionState {
    <#
    .SYNOPSIS
        Returns a copy of a session record with live state (messages/settings) and LastUsed updated.
    .DESCRIPTION
        Pure. Used to snapshot the live conversation/settings into the active record before saving.
        Does not mutate the input record. Keeps Name/WorkingDir/Created/Pinned from the original.
    .PARAMETER Session
        The existing record.
    .PARAMETER Messages
        The conversation history to store.
    .PARAMETER Model / Role / Provider
        Current settings.
    .PARAMETER Now
        ISO-8601 timestamp for LastUsed.
    .EXAMPLE
        Set-GenAISessionState -Session $s -Messages $h -Model $m -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Session,
        [object[]]$Messages = @(),
        [string]$Model = '',
        [string]$Role = '',
        [string]$Provider = '',
        [Parameter(Mandatory = $true)][string]$Now
    )
    @{
        Name = [string]$Session.Name; WorkingDir = [string]$Session.WorkingDir
        Created = [string]$Session.Created; LastUsed = $Now; Pinned = [bool]$Session.Pinned
        Model = $Model; Role = $Role; Provider = $Provider; Messages = @($Messages)
    }
}
```
- [ ] **Step 4: run → PASS; lint.**
- [ ] **Step 5: commit** (`feat: pure session record builders (new + state snapshot)` + trailer).

---

### Task 3: `Save-GenAISession` + `Import-GenAISession`

**Files:** Create `Private/Save-GenAISession.ps1`, `Private/Import-GenAISession.ps1` ; Test `tests/Private.SessionStore.Tests.ps1`

**Interfaces:**
- `Save-GenAISession -Session <record> [-Root <dir>]` — writes `<Root>/<safe(Name)>/session.json`; `-Root` defaults to `Get-GenAISessionPath`.
- `Import-GenAISession -Name <string> [-Root <dir>] -> <record>|$null` — loads + normalizes `Messages` to `@{role;content}` hashtables; `$null` on missing/corrupt (no throw).

**Consumes:** `Get-GenAISessionPath`, `ConvertTo-GenAISessionSafeName` (Task 1).

- [ ] **Step 1: failing test**
```powershell
# tests/Private.SessionStore.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Save/Import-GenAISession' {
    It 'round-trips a record through the registry' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'S'
            $rec = New-GenAISessionRecord -Name 'My Proj' -WorkingDir 'C:\work' -Model 'm' -Now '2026-06-18T00:00:00'
            $rec.Messages = @(@{ role='user'; content='hi' })
            Save-GenAISession -Session $rec -Root $root
            $loaded = Import-GenAISession -Name 'My Proj' -Root $root
            $loaded.Name | Should -Be 'My Proj'; $loaded.WorkingDir | Should -Be 'C:\work'
            @($loaded.Messages).Count | Should -Be 1
            $loaded.Messages[0].role | Should -Be 'user'; $loaded.Messages[0].content | Should -Be 'hi'
        }
    }
    It 'returns $null for a missing session' {
        InModuleScope PowerGenAI {
            Import-GenAISession -Name 'nope' -Root (Join-Path $TestDrive 'S') | Should -BeNullOrEmpty
        }
    }
    It 'returns $null for a corrupt record without throwing' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'S2'; $dir = Join-Path $root 'bad'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'session.json') -Value '{ not json'
            { Import-GenAISession -Name 'bad' -Root $root } | Should -Not -Throw
            Import-GenAISession -Name 'bad' -Root $root | Should -BeNullOrEmpty
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: implement**
```powershell
# Private/Save-GenAISession.ps1
function Save-GenAISession {
    <#
    .SYNOPSIS
        Writes one session record to the registry (<Root>\<safe-name>\session.json).
    .DESCRIPTION
        Creates the per-session directory under -Root (default Get-GenAISessionPath) and serializes
        the record as JSON. The folder name is the sanitized session Name.
    .PARAMETER Session
        The record to write.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAISessionPath.
    .EXAMPLE
        Save-GenAISession -Session $rec
    .NOTES
        PowerShell 7.6+. Private (not exported). Touches the sessions registry only.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user session record; not destructive system state.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Session,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    $safe = ConvertTo-GenAISessionSafeName -Name ([string]$Session.Name)
    $dir = Join-Path $Root $safe
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Session | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $dir 'session.json') -Encoding UTF8
}
```
```powershell
# Private/Import-GenAISession.ps1
function Import-GenAISession {
    <#
    .SYNOPSIS
        Loads one session record from the registry, or $null if missing/corrupt.
    .DESCRIPTION
        Reads <Root>\<safe-name>\session.json, normalizes Messages to @{ role; content } hashtables,
        and returns the record. Returns $null (no throw) when the file is absent or unparsable.
    .PARAMETER Name
        Session display name (sanitized to find the folder).
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAISessionPath.
    .EXAMPLE
        Import-GenAISession -Name 'My Proj'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    $safe = ConvertTo-GenAISessionSafeName -Name $Name
    $file = Join-Path (Join-Path $Root $safe) 'session.json'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { $obj = (Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop) } catch { return $null }
    if (-not $obj) { return $null }
    $messages = @()
    foreach ($m in @($obj.Messages)) { $messages += @{ role = [string]$m.role; content = [string]$m.content } }
    @{
        Name = [string]$obj.Name; WorkingDir = [string]$obj.WorkingDir
        Created = [string]$obj.Created; LastUsed = [string]$obj.LastUsed; Pinned = [bool]$obj.Pinned
        Model = [string]$obj.Model; Role = [string]$obj.Role; Provider = [string]$obj.Provider; Messages = $messages
    }
}
```
- [ ] **Step 4: run → PASS; lint.**
- [ ] **Step 5: commit** (`feat: session record save/import (registry round-trip)` + trailer).

---

### Task 4: `Get-GenAISessionList`

**Files:** Create `Private/Get-GenAISessionList.ps1` ; Test `tests/Private.SessionList.Tests.ps1`

**Interfaces:** `Get-GenAISessionList [-Root <dir>] -> @(records)` sorted `Pinned` desc then `LastUsed` desc; skips corrupt records; `@()` when none.
**Consumes:** `Get-GenAISessionPath`, `Import-GenAISession`.

- [ ] **Step 1: failing test**
```powershell
# tests/Private.SessionList.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAISessionList' {
    It 'returns empty when there are no sessions' {
        InModuleScope PowerGenAI { @(Get-GenAISessionList -Root (Join-Path $TestDrive 'none')).Count | Should -Be 0 }
    }
    It 'sorts pinned first, then by LastUsed descending' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'S'
            Save-GenAISession -Root $root -Session (New-GenAISessionRecord -Name 'old'    -WorkingDir 'C:\a' -Model 'm' -Now '2026-06-01T00:00:00')
            $mid = New-GenAISessionRecord -Name 'mid' -WorkingDir 'C:\b' -Model 'm' -Now '2026-06-10T00:00:00'
            Save-GenAISession -Root $root -Session $mid
            $pin = New-GenAISessionRecord -Name 'pinnedone' -WorkingDir 'C:\c' -Model 'm' -Now '2026-06-05T00:00:00'; $pin.Pinned = $true
            Save-GenAISession -Root $root -Session $pin
            $list = @(Get-GenAISessionList -Root $root)
            $list[0].Name | Should -Be 'pinnedone'   # pinned first
            $list[1].Name | Should -Be 'mid'         # then most-recent unpinned
            $list[2].Name | Should -Be 'old'
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: implement**
```powershell
# Private/Get-GenAISessionList.ps1
function Get-GenAISessionList {
    <#
    .SYNOPSIS
        Enumerates all session records, sorted pinned-first then most-recently-used.
    .DESCRIPTION
        Reads each <Root>\<name>\session.json via Import-GenAISession (skipping corrupt ones) and
        returns the records sorted by Pinned (desc) then LastUsed (desc). -Root defaults to
        Get-GenAISessionPath. Never crawls outside the registry.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAISessionPath.
    .EXAMPLE
        Get-GenAISessionList
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    $recs = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'session.json')) {
            $r = Import-GenAISession -Name $d.Name -Root $Root
            if ($r) { $recs.Add($r) }
        }
    }
    @($recs | Sort-Object @{ Expression = { [bool]$_.Pinned }; Descending = $true }, @{ Expression = { [string]$_.LastUsed }; Descending = $true })
}
```
> Note: folder name = sanitized name; `Import-GenAISession -Name $d.Name` re-sanitizes (idempotent on an already-safe name), so it resolves the same folder.
- [ ] **Step 4: run → PASS; lint.**
- [ ] **Step 5: commit** (`feat: Get-GenAISessionList (pinned-first, recent)` + trailer).

---

### Task 5: `Invoke-GenAINativeCommand -WorkingDirectory`

**Files:** Modify `Public/Invoke-GenAINativeCommand.ps1` ; Test `tests/Public.NativeCommandCwd.Tests.ps1`

**Interfaces:** `Invoke-GenAINativeCommand -CommandLine <string> [-WorkingDirectory <dir>]` — when `-WorkingDirectory` is a real dir, runs the command with that as cwd (`Push-Location`/`Pop-Location` in `finally`); original cwd restored after (and on error).

- [ ] **Step 1: failing test**
```powershell
# tests/Public.NativeCommandCwd.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAINativeCommand -WorkingDirectory' {
    It 'runs in the given directory and restores the original cwd' {
        InModuleScope PowerGenAI {
            $target = (Get-Item $TestDrive).FullName
            $before = (Get-Location).Path
            $out = Invoke-GenAINativeCommand -CommandLine '(Get-Location).Path' -WorkingDirectory $target
            ([string]$out).TrimEnd('\') | Should -Be ($target.TrimEnd('\'))
            (Get-Location).Path | Should -Be $before
        }
    }
    It 'restores cwd even when the command throws' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $before = (Get-Location).Path
            Invoke-GenAINativeCommand -CommandLine 'throw "boom"' -WorkingDirectory (Get-Item $TestDrive).FullName
            (Get-Location).Path | Should -Be $before
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: modify** — add the parameter and wrap execution:
```powershell
    param([string]$CommandLine, [string]$WorkingDirectory)
```
Replace the `try { Invoke-Expression ... } catch { ... }` block with:
```powershell
    $pushed = $false
    try {
        if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory) -and (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) {
            Push-Location -LiteralPath $WorkingDirectory; $pushed = $true
        }
        Invoke-Expression -Command $CommandLine
    } catch {
        Write-Host ("• Command error: " + $_.Exception.Message) -ForegroundColor Red
    } finally {
        if ($pushed) { Pop-Location }
    }
```
(Keep the empty-input guard and the registration block unchanged.)
- [ ] **Step 4: run the new test + the FULL suite (this is a shared command) → PASS; lint.**
- [ ] **Step 5: commit** (`feat: Invoke-GenAINativeCommand runs in an optional -WorkingDirectory` + trailer).

---

### Task 6: `Set-GenAISession` scaffold + `list` + `pin`/`unpin`

**Files:** Create `Public/Set-GenAISession.ps1` ; Test `tests/Public.Session.Tests.ps1`

**Interfaces:**
- Registers `/session`. `Set-GenAISession -CommandInput <string>`.
- No-arg / `list` → prints sessions (pinned-first, active marked `*`, name + working dir).
- `pin <name>` / `unpin <name>` → set/clear `Pinned` (load record, mutate, save). Active session tracked in `$script:genAIActiveSession`.
- Uses registry root `Get-GenAISessionPath` (no `-Root` param on the command; tests set up records under the real path is avoided — instead tests mock `Get-GenAISessionPath` to a TestDrive path).

**Consumes:** `Get-GenAISessionList`, `Import-GenAISession`, `Save-GenAISession`.

- [ ] **Step 1: failing test**
```powershell
# tests/Public.Session.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAISession list/pin' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'alpha' -WorkingDir 'C:\a' -Model 'm' -Now '2026-06-01T00:00:00')
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'beta'  -WorkingDir 'C:\b' -Model 'm' -Now '2026-06-02T00:00:00')
            $script:genAIActiveSession = $null
        }
    }
    It 'registers the session command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.Keys | Should -Contain 'session' }
    }
    It 'lists sessions' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'list'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'alpha' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'beta' } -Times 1
        }
    }
    It 'pins a session' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'pin alpha'
            (Import-GenAISession -Name 'alpha').Pinned | Should -BeTrue
        }
    }
    It 'unpins a session' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'pin alpha'
            Set-GenAISession -CommandInput 'unpin alpha'
            (Import-GenAISession -Name 'alpha').Pinned | Should -BeFalse
        }
    }
    It 'warns on an unknown subcommand' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'frobnicate'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Unknown|usage|Usage' } -Times 1
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: implement** (scaffold with the subcommand switch; `new`/`switch`/`rename`/`rm` added in Tasks 7-8 — include their cases as small stubs that call internal helpers added later, OR structure the switch so Tasks 7/8 fill them in. For THIS task, implement `list`, `pin`, `unpin`, and the unknown-subcommand branch; leave `new`/`switch`/`rename`/`rm` to print "not yet" placeholders that Tasks 7-8 REPLACE):
```powershell
# Public/Set-GenAISession.ps1
function Set-GenAISession {
    <#
    .SYNOPSIS
        Lists, switches, and manages sessions/workspaces (the /session command).
    .DESCRIPTION
        Subcommands: (none)/list, new <name> [path], switch <name>, rename [old] <new>, rm <name>,
        pin <name>, unpin <name>. Sessions persist under %APPDATA%\PowerGenAI\Sessions and bind a
        conversation + settings to a working directory. The active session is $script:genAIActiveSession.
    .PARAMETER CommandInput
        The subcommand and its arguments.
    .EXAMPLE
        /session switch my-proj
    .NOTES
        PowerShell 7.6+. Registered as /session.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Manages per-user session records and in-memory session state.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $parts = ([string]$CommandInput).Trim() -split '\s+', 2
    $sub = ($parts[0]).ToLower()
    $rest = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }
    $activeName = if ($script:genAIActiveSession) { [string]$script:genAIActiveSession.Name } else { '' }

    switch ($sub) {
        { $_ -in @('', 'list') } {
            $list = @(Get-GenAISessionList)
            if ($list.Count -eq 0) { Write-Host "`n• No sessions yet. /session new <name> creates one.`n" -ForegroundColor Yellow; return }
            Write-Host "`nSessions:" -ForegroundColor Cyan
            foreach ($s in $list) {
                $mark = if ([string]$s.Name -eq $activeName) { '* ' } else { '  ' }
                $pin = if ([bool]$s.Pinned) { '[pinned] ' } else { '' }
                Write-Host ("  " + $mark + $pin + [string]$s.Name + "   " + [string]$s.WorkingDir) -ForegroundColor Gray
            }
            Write-Host "  /session switch <name> | new <name> [path] | pin <name> | rm <name>`n" -ForegroundColor DarkGray
            return
        }
        'pin'   { Set-GenAISessionPinFlag -Name $rest -Pinned $true;  return }
        'unpin' { Set-GenAISessionPinFlag -Name $rest -Pinned $false; return }
        'new'    { Write-Host "• (new) implemented in Task 7" -ForegroundColor DarkGray; return }
        'switch' { Write-Host "• (switch) implemented in Task 7" -ForegroundColor DarkGray; return }
        'rename' { Write-Host "• (rename) implemented in Task 8" -ForegroundColor DarkGray; return }
        'rm'     { Write-Host "• (rm) implemented in Task 8" -ForegroundColor DarkGray; return }
        default  { Write-Host ("`n• Unknown /session subcommand '" + $sub + "'. Usage: /session [list|new|switch|rename|rm|pin|unpin]`n") -ForegroundColor Yellow; return }
    }
}

function Set-GenAISessionPinFlag {
    <#
    .SYNOPSIS
        Sets or clears the Pinned flag on a session record (helper for /session pin|unpin).
    .DESCRIPTION
        Loads the named session, sets Pinned, and saves it. Warns if not found. Private helper.
    .PARAMETER Name
        Session name.
    .PARAMETER Pinned
        New pinned state.
    .EXAMPLE
        Set-GenAISessionPinFlag -Name 'demo' -Pinned $true
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Toggles a per-user record flag.')]
    [CmdletBinding()]
    param([string]$Name, [bool]$Pinned)
    if ([string]::IsNullOrWhiteSpace($Name)) { Write-Host "`n• Usage: /session pin <name>`n" -ForegroundColor Yellow; return }
    $rec = Import-GenAISession -Name $Name
    if (-not $rec) { Write-Host ("`n• No session named '" + $Name + "'.`n") -ForegroundColor Yellow; return }
    $rec.Pinned = $Pinned
    Save-GenAISession -Session $rec
    if ($script:genAIActiveSession -and [string]$script:genAIActiveSession.Name -eq [string]$rec.Name) { $script:genAIActiveSession.Pinned = $Pinned }
    Write-Host ("`n• " + (if ($Pinned) { 'Pinned' } else { 'Unpinned' }) + " '" + $rec.Name + "'.`n") -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name 'session' -Description 'Manage sessions/workspaces (/session list|new|switch|rename|rm|pin)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAISession -CommandInput $CommandInput
}
```
- [ ] **Step 4: run the new test + FULL suite → PASS; lint.**
- [ ] **Step 5: commit** (`feat: /session command scaffold + list + pin/unpin` + trailer).

---

### Task 7: `/session new` + `switch` (lifecycle)

**Files:** Modify `Public/Set-GenAISession.ps1` ; Test: append to `tests/Public.Session.Tests.ps1`

**Interfaces (Produces):** after `new`/`switch`, `$script:genAIActiveSession` is the target record, `$script:genAISessionWorkingDir` = its WorkingDir, and `$script:genAIChatHistory`/`genAIActiveModel`/`genAIActiveRole`/`genAIProvider` reflect it. `new <name> [path]` creates+activates (empty conversation; path default = current session dir or `(Get-Location).Path`). `switch <name>` snapshots the current active session (save), then loads+applies the target; corrupt/missing target → warn + keep current.

**Consumes:** `New-GenAISessionRecord`, `Set-GenAISessionState`, `Save-GenAISession`, `Import-GenAISession`, `Get-GenAIDefaultModel`, `Import-GenAIProjectContext`.

- [ ] **Step 1: failing test (append)**
```powershell
Describe 'Set-GenAISession new/switch' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            $script:genAIActiveSession = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'm0'; $script:genAIActiveRole = $null; $script:genAIProvider = $null
            $script:genAISessionWorkingDir = $null
        }
    }
    It 'new creates and activates a session bound to the given path' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Set-GenAISession -CommandInput "new demo `"$p`""
            $script:genAIActiveSession.Name | Should -Be 'demo'
            $script:genAISessionWorkingDir | Should -Be $p
            @($script:genAIChatHistory).Count | Should -Be 0
            (Import-GenAISession -Name 'demo') | Should -Not -BeNullOrEmpty
        }
    }
    It 'switch saves the current conversation and restores the target' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Set-GenAISession -CommandInput "new one `"$p`""
            $script:genAIChatHistory = @(@{ role='user'; content='in one' }, @{ role='assistant'; content='ok' })
            Set-GenAISession -CommandInput "new two `"$p`""        # creating two saves one? no - new just creates+activates
            # explicitly switch back to one and confirm its history came back
            Set-GenAISession -CommandInput 'switch one'
            $script:genAIActiveSession.Name | Should -Be 'one'
            @($script:genAIChatHistory | Where-Object { $_.content -eq 'in one' }).Count | Should -Be 1
        }
    }
    It 'switch to a missing session warns and keeps the current one' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Set-GenAISession -CommandInput "new keep `"$p`""
            Set-GenAISession -CommandInput 'switch ghost'
            $script:genAIActiveSession.Name | Should -Be 'keep'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'ghost|No session' } -Times 1
        }
    }
}
```
> Note: `new` must SAVE the currently-active session before creating the new one (so switching back restores it). Make `new` snapshot+save the current active session first (same as `switch`'s save step), then create+activate. The "switch back to one" assertion relies on that.

- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: implement** — replace the `new`/`switch` placeholder cases. Add an internal `Save-GenAIActiveSession` helper and a `Switch-GenAISessionTo` helper, both in this file:
```powershell
        'new' {
            $argParts = $rest -split '\s+', 2
            $name = ($argParts[0]).Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /session new <name> [path]`n" -ForegroundColor Yellow; return }
            $path = if ($argParts.Count -gt 1) { $argParts[1].Trim().Trim('"') }
                    elseif ($script:genAISessionWorkingDir) { [string]$script:genAISessionWorkingDir }
                    else { (Get-Location).Path }
            if (-not (Test-Path -LiteralPath $path -PathType Container)) { Write-Host ("`n• Not a directory: " + $path + "`n") -ForegroundColor Yellow; return }
            if (Import-GenAISession -Name $name) { Write-Host ("`n• A session named '" + $name + "' already exists. Use /session switch " + $name + ".`n") -ForegroundColor Yellow; return }
            Save-GenAIActiveSession
            $now = (Get-Date).ToString('o')
            $rec = New-GenAISessionRecord -Name $name -WorkingDir ((Resolve-Path -LiteralPath $path).Path) -Model (if ($script:genAIActiveModel) { $script:genAIActiveModel } else { (Get-GenAIDefaultModel) }) -Role ([string]$(if($script:genAIActiveRole){$script:genAIActiveRole.Name})) -Provider ([string]$(if($script:genAIProvider){$script:genAIProvider.Name})) -Now $now
            Save-GenAISession -Session $rec
            Switch-GenAISessionTo -Session $rec
            Write-Host ("`n• Created and switched to session '" + $name + "' (" + $rec.WorkingDir + ").`n") -ForegroundColor Cyan
            return
        }
        'switch' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /session switch <name>`n" -ForegroundColor Yellow; return }
            $target = Import-GenAISession -Name $name
            if (-not $target) { Write-Host ("`n• No session named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            Save-GenAIActiveSession
            Switch-GenAISessionTo -Session $target
            Write-Host ("`n• Switched to session '" + $target.Name + "' (" + $target.WorkingDir + ").`n") -ForegroundColor Cyan
            return
        }
```
Add these two helpers in the same file (above the Register call):
```powershell
function Save-GenAIActiveSession {
    <#
    .SYNOPSIS
        Snapshots the live conversation + settings into the active session record and persists it.
    .DESCRIPTION
        No-op when no session is active. Uses Set-GenAISessionState to update Messages/Model/Role/
        Provider/LastUsed without mutating other fields, then Save-GenAISession.
    .EXAMPLE
        Save-GenAIActiveSession
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Persists the in-memory session.')]
    [CmdletBinding()]
    param()
    if (-not $script:genAIActiveSession) { return }
    $now = (Get-Date).ToString('o')
    $role = [string]$(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name })
    $prov = [string]$(if ($script:genAIProvider) { $script:genAIProvider.Name })
    $snap = Set-GenAISessionState -Session $script:genAIActiveSession -Messages @($script:genAIChatHistory) -Model ([string]$script:genAIActiveModel) -Role $role -Provider $prov -Now $now
    $script:genAIActiveSession = $snap
    Save-GenAISession -Session $snap
}

function Switch-GenAISessionTo {
    <#
    .SYNOPSIS
        Makes the given session record the active one: applies its state and working dir.
    .DESCRIPTION
        Replaces $script:genAIChatHistory and settings from the record, sets the active session +
        working dir, reloads the working dir's POWERGENAI.md into $script:genAIProjectContext, updates
        LastUsed, and requests a TUI repaint. Does NOT change the host shell cwd.
    .PARAMETER Session
        The target session record.
    .EXAMPLE
        Switch-GenAISessionTo -Session $rec
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets in-memory session state.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Session)
    $script:genAIChatHistory = @($Session.Messages)
    if ([string]$Session.Model) { $script:genAIActiveModel = [string]$Session.Model }
    $script:genAISessionWorkingDir = [string]$Session.WorkingDir
    $Session.LastUsed = (Get-Date).ToString('o')
    $script:genAIActiveSession = $Session
    Save-GenAISession -Session $Session
    try {
        $local = Join-Path ([string]$Session.WorkingDir) 'POWERGENAI.md'
        $script:genAIProjectContext = (Import-GenAIProjectContext -LocalPath $local).Context
    } catch { }
    $script:genAITuiForceRepaint = $true
}
```
> Role/provider restoration: this task sets model + history + working dir + project context. Re-activating the *role object* and *provider object* from their names is left minimal here (model is the high-value one); Task 9/later may enrich. The test asserts name/history/working-dir, not role-object rehydration.
- [ ] **Step 4: run the appended tests + FULL suite → PASS; lint.**
- [ ] **Step 5: commit** (`feat: /session new + switch (snapshot/restore lifecycle)` + trailer).

---

### Task 8: `/session rename` + `rm`

**Files:** Modify `Public/Set-GenAISession.ps1` ; Test: append to `tests/Public.Session.Tests.ps1`

**Interfaces:** `rename [old] <new>` (old defaults to active) renames the folder + record Name; `rm <name>` deletes the session dir. Guards: never delete the only session; if deleting the active session, switch to the most-recent remaining first; if none remain, that's allowed only via `rm` of a non-active when others exist — never leave zero by recreating nothing (just refuse to delete the last one).

**Consumes:** `Import-GenAISession`, `Save-GenAISession`, `Get-GenAISessionList`, `Get-GenAISessionPath`, `ConvertTo-GenAISessionSafeName`, `Switch-GenAISessionTo` (Task 7).

- [ ] **Step 1: failing test (append)**
```powershell
Describe 'Set-GenAISession rename/rm' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'aaa' -WorkingDir $p -Model 'm' -Now '2026-06-01T00:00:00')
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'bbb' -WorkingDir $p -Model 'm' -Now '2026-06-02T00:00:00')
            $script:genAIActiveSession = Import-GenAISession -Name 'aaa'
            $script:genAIChatHistory = @()
        }
    }
    It 'renames a session' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rename bbb ccc'
            Import-GenAISession -Name 'bbb' | Should -BeNullOrEmpty
            (Import-GenAISession -Name 'ccc').Name | Should -Be 'ccc'
        }
    }
    It 'removes a non-active session' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rm bbb'
            Import-GenAISession -Name 'bbb' | Should -BeNullOrEmpty
            @(Get-GenAISessionList).Count | Should -Be 1
        }
    }
    It 'removing the active session switches to the remaining one' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rm aaa'   # aaa is active
            Import-GenAISession -Name 'aaa' | Should -BeNullOrEmpty
            $script:genAIActiveSession.Name | Should -Be 'bbb'
        }
    }
    It 'refuses to remove the last session' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rm bbb'
            Set-GenAISession -CommandInput 'rm aaa'   # would be the last
            @(Get-GenAISessionList).Count | Should -Be 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'last|only|cannot' } -Times 1
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: implement** — replace the `rename`/`rm` placeholders:
```powershell
        'rename' {
            $rp = $rest -split '\s+', 2
            if ($rp.Count -eq 1) { $old = $activeName; $new = ($rp[0]).Trim('"') } else { $old = ($rp[0]).Trim('"'); $new = ($rp[1]).Trim().Trim('"') }
            if ([string]::IsNullOrWhiteSpace($old) -or [string]::IsNullOrWhiteSpace($new)) { Write-Host "`n• Usage: /session rename [old] <new>`n" -ForegroundColor Yellow; return }
            $rec = Import-GenAISession -Name $old
            if (-not $rec) { Write-Host ("`n• No session named '" + $old + "'.`n") -ForegroundColor Yellow; return }
            if (Import-GenAISession -Name $new) { Write-Host ("`n• A session named '" + $new + "' already exists.`n") -ForegroundColor Yellow; return }
            $root = Get-GenAISessionPath
            $oldDir = Join-Path $root (ConvertTo-GenAISessionSafeName -Name $old)
            $rec.Name = $new
            Save-GenAISession -Session $rec        # writes the new-name folder
            $newDir = Join-Path $root (ConvertTo-GenAISessionSafeName -Name $new)
            if ((Test-Path -LiteralPath $oldDir) -and ($oldDir -ne $newDir)) { Remove-Item -LiteralPath $oldDir -Recurse -Force }
            if ($script:genAIActiveSession -and [string]$script:genAIActiveSession.Name -eq $old) { $script:genAIActiveSession.Name = $new }
            Write-Host ("`n• Renamed '" + $old + "' to '" + $new + "'.`n") -ForegroundColor Cyan
            return
        }
        'rm' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /session rm <name>`n" -ForegroundColor Yellow; return }
            $rec = Import-GenAISession -Name $name
            if (-not $rec) { Write-Host ("`n• No session named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            if (@(Get-GenAISessionList).Count -le 1) { Write-Host "`n• Cannot remove the last session.`n" -ForegroundColor Yellow; return }
            $isActive = ($activeName -eq [string]$rec.Name)
            $dir = Join-Path (Get-GenAISessionPath) (ConvertTo-GenAISessionSafeName -Name $name)
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
            Write-Host ("`n• Removed session '" + $name + "'.`n") -ForegroundColor Cyan
            if ($isActive) {
                $next = @(Get-GenAISessionList)[0]
                if ($next) { Switch-GenAISessionTo -Session $next; Write-Host ("• Now on '" + $next.Name + "'.`n") -ForegroundColor Cyan }
            }
            return
        }
```
- [ ] **Step 4: run the appended tests + FULL suite → PASS; lint.**
- [ ] **Step 5: commit** (`feat: /session rename + rm (with last-session and active guards)` + trailer).

---

### Task 9: `Start-GenAIChat` startup activation

**Files:** Modify `Public/Start-GenAIChat.ps1` ; Test: append to `tests/Public.StartGenAIChat.Tests.ps1`

**Interfaces (Produces):** at startup `$script:genAIActiveSession` and `$script:genAISessionWorkingDir` are set; the most-recently-used session is activated (history/model/working dir restored), or a `default` session bound to the launch cwd is created when none exist.

**Consumes:** `Get-GenAISessionList`, `New-GenAISessionRecord`, `Save-GenAISession`, `Switch-GenAISessionTo`, `Get-GenAIDefaultModel`.

- [ ] **Step 1: failing test (append)**
```powershell
Describe 'Start-GenAIChat session activation' {
    It 'creates and activates a default session when none exist' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $root }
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
            $root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $root }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $true }; Mock Invoke-GenAITuiLoop { $true }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'recent' -WorkingDir $p -Model 'm' -Now '2026-06-18T10:00:00')
            Start-GenAIChat | Out-Null
            $script:genAIActiveSession.Name | Should -Be 'recent'
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: modify** — in `Start-GenAIChat`, after the theme/session-state init and BEFORE `if ($useTui)`, add:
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
(Placed after `$script:genAISessionUsage = ...` and the theme line; `Switch-GenAISessionTo` sets history/model/working dir/project context. Note this overrides the fresh `$script:genAIChatHistory = @()` set just above when resuming — intended: resume restores history. The existing session-init-order regression test must still pass; run it.)
- [ ] **Step 4: run the appended tests + `tests/Public.StartGenAIChat.Tests.ps1` + FULL suite → PASS; lint.**
- [ ] **Step 5: commit** (`feat: Start-GenAIChat activates/creates a session at startup` + trailer).

---

### Task 10: dispatch wiring — run native commands in the session dir

**Files:** Modify `Private/Invoke-GenAITuiLoop.ps1`, `Public/Start-GenAIChat.ps1` (classic dispatch) ; Test: extend an existing or add `tests/Private.SessionDispatch.Tests.ps1`

**Interfaces:** the `!`/`/run` dispatch passes `-WorkingDirectory $script:genAISessionWorkingDir` to `Invoke-GenAINativeCommand` in BOTH the TUI loop and the classic loop.

- [ ] **Step 1: failing test**
```powershell
# tests/Private.SessionDispatch.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'classic ! dispatch uses the session working dir' {
    It 'passes -WorkingDirectory to Invoke-GenAINativeCommand' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new(); $script:q.Enqueue('!Get-Location'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'x' } $script:q.Dequeue() }
            Mock Show-GenAIBanner { }; Mock Write-Host { }; Mock Clear-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Get-GenAISessionList { @() }                       # force default-session creation
            Mock Save-GenAISession { }
            Mock Test-GenAITuiSupported { $false }                   # go classic
            $script:capturedWd = $null
            Mock Invoke-GenAINativeCommand { $script:capturedWd = $WorkingDirectory }
            Start-GenAIChat -PersistHistory:$false | Out-Null
            $script:capturedWd | Should -Not -BeNullOrEmpty
        }
    }
}
```
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: modify both dispatchers.**
  - `Public/Start-GenAIChat.ps1` classic loop: `Invoke-GenAINativeCommand -CommandLine $userInput.Substring(1) | Out-Host` → `Invoke-GenAINativeCommand -CommandLine $userInput.Substring(1) -WorkingDirectory $script:genAISessionWorkingDir | Out-Host`.
  - `Private/Invoke-GenAITuiLoop.ps1` SubmitLine `!` branch: `@(Invoke-GenAINativeCommand -CommandLine $userInput.Substring(1) *>&1)` → add `-WorkingDirectory $script:genAISessionWorkingDir`.
- [ ] **Step 4: run the new test + FULL suite → PASS; lint.**
- [ ] **Step 5: commit** (`feat: run !/run in the active session working directory` + trailer).

---

### Task 11: `/export` + `/attach` resolve against the session dir

**Files:** Modify `Public/Export-GenAIConversation.ps1`, `Public/Add-GenAIAttachment.ps1` ; Test: append to their existing test files (`tests/Public.HistoryExport.Tests.ps1`, `tests/Public.AddGenAIAttachment.Tests.ps1`)

**Interfaces:** when `$script:genAISessionWorkingDir` is set, `/export` with no path writes into that dir (filename unchanged), and `/attach <relativePath>` resolves the relative path against that dir.

- [ ] **Step 1: failing tests (append to each file)**
```powershell
# in tests/Public.AddGenAIAttachment.Tests.ps1
Describe 'Add-GenAIAttachment resolves relative paths against the session dir' {
    It 'stages a file given relative to the session working dir' {
        InModuleScope PowerGenAI {
            $dir = (Get-Item $TestDrive).FullName
            Set-Content -LiteralPath (Join-Path $dir 'note.txt') -Value 'hello'
            $script:genAISessionWorkingDir = $dir
            $script:genAIPendingAttachment = $null
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput 'note.txt'
            $script:genAIPendingAttachment | Should -Not -BeNullOrEmpty
            $script:genAIPendingAttachment.Content | Should -Match 'hello'
        }
    }
}
```
```powershell
# in tests/Public.HistoryExport.Tests.ps1
Describe 'Export-GenAIConversation defaults to the session dir' {
    It 'writes the transcript into the session working dir when no path is given' {
        InModuleScope PowerGenAI {
            $dir = (Get-Item $TestDrive).FullName
            $script:genAISessionWorkingDir = $dir
            $script:genAIChatHistory = @(@{ role='user'; content='hi' }, @{ role='assistant'; content='yo' })
            Mock Write-Host { }
            Export-GenAIConversation -CommandInput ''
            @(Get-ChildItem -LiteralPath $dir -Filter 'chat-*.md').Count | Should -BeGreaterThan 0
        }
    }
}
```
(Match the actual exported filename pattern in `Export-GenAIConversation`; adjust the filter glob to it.)
- [ ] **Step 2: run → FAIL.**
- [ ] **Step 3: modify**
  - `Add-GenAIAttachment.ps1`: before `Test-Path $arg`, if `$arg` is not rooted and `$script:genAISessionWorkingDir` is set, set `$arg = Join-Path $script:genAISessionWorkingDir $arg`. Use `[System.IO.Path]::IsPathRooted($arg)` to detect relative.
  - `Export-GenAIConversation.ps1`: where it computes the default output path (currently under `%APPDATA%\PowerGenAI\exports`), if `$script:genAISessionWorkingDir` is set, use that dir as the default output directory (keep the same filename). Read the file first to find the exact default-path code and change only that default branch (an explicit `path` arg still wins; resolve a relative arg against the session dir too).
- [ ] **Step 4: run both appended tests + FULL suite → PASS; lint.**
- [ ] **Step 5: commit** (`feat: /export + /attach resolve against the session working dir` + trailer).

---

### Task 12: docs + full verification

**Files:** Modify `CLAUDE.md`, `docs/claude-code-parity.md`, `README.md`

- [ ] **Step 1: full verify** — `pwsh -NoProfile -File ./build.ps1 -Task Lint` (0 Errors) and `pwsh -NoProfile -File ./build.ps1 -Task Test` (all green).
- [ ] **Step 2: docs**
  - `CLAUDE.md`: add the session model — `/session list|new|switch|rename|rm|pin`, the `%APPDATA%\PowerGenAI\Sessions` registry, the session helpers (`Get-GenAISessionPath`/`New-GenAISessionRecord`/`Save`/`Import`/`Get-GenAISessionList`/`Set-GenAISessionState`), the internal session working dir applied to `!`/`/run`/`/export`/`/attach`/`POWERGENAI.md`, and startup resuming the most-recently-used session.
  - `docs/claude-code-parity.md`: note sessions/workspaces shipped (Sub-project A: core + `/session`); B (switcher panel) and C (picker + conversations reconciliation) remaining.
  - `README.md`: add `/session` to the command table and a short "Sessions / workspaces" subsection (registry, working dir, switching, startup-resume).
- [ ] **Step 3: commit** (`docs: session core (/session, workspaces)` + trailer).

---

## Self-Review (author)

- **Spec coverage:** registry+record (T1-T3), list/sort (T4), native-cwd (T5), `/session` list/pin (T6), new/switch lifecycle incl. snapshot/restore + POWERGENAI.md reload (T7), rename/rm with guards (T8), startup activate/create (T9), dispatch cwd wiring (T10), export/attach cwd (T11), docs (T12). Working-dir wire points §5 all covered (native T5/T10, project context T7/T9, export+attach T11). Non-goals respected (no panel, no conversations changes, /buildfeature untouched, no host-shell Set-Location).
- **Type consistency:** the record shape `@{ Name; WorkingDir; Created; LastUsed; Pinned; Model; Role; Provider; Messages }` is used identically across T2/T3/T4/T6/T7/T8/T9; `-Root` on Save/Import/List; `$script:genAIActiveSession` / `$script:genAISessionWorkingDir` set by T7's `Switch-GenAISessionTo` and consumed by T9/T10/T11. `Save-GenAIActiveSession` / `Switch-GenAISessionTo` defined in T7, reused in T8/T9.
- **Watch points:** T7's `new` must save the active session first (the switch-back test depends on it) — called out in-task. T9 changes startup to resume history (behavior change, flagged in spec §6) — the init-order regression test must stay green. T6 ships `new/switch/rename/rm` as placeholder cases that T7/T8 replace; between T6 and T8 those subcommands are stubs (suite still green — stubs just print).
- **Risk:** the `Push`/`Pop-Location` `finally` (T5) and the never-zero-sessions guard (T8) are the load-bearing safety pieces; both have explicit tests.

# Retire the Conversations Store Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate saved conversations into the session registry at startup, then remove the six deprecated conversation commands.

**Architecture:** A pure converter turns a parsed conversation into a session record; an idempotent IO orchestrator imports every `conversations\*.json` into the registry (collision-suffixed, mtime-dated) and renames the folder to a backup; `Start-GenAIChat` runs it once at launch; the six commands and their tests are deleted; `/doctor` reports sessions.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** New helpers in `Private/`. Pure helpers take values (incl. `-Now`) and return values; no `Get-Date`/I/O inside them.
- **Tests never hit the network/host/real user data.** Pester 5, `InModuleScope PowerGenAI`. Session/conversation IO uses TestDrive + mocked `Get-GenAISessionPath`/`Get-GenAIConversationPath`. **The startup migration MUST be mocked in `Start-GenAIChat` tests** so a test run never renames the real `conversations\` folder.
- **Migration is idempotent:** rename `conversations\` → `conversations.migrated\` as the done-marker + retained backup; never throws; per-file failures skipped.
- **`/export` and shared helpers stay:** `Export-GenAIConversation`, `Get-GenAIConversationPath`, `Get-GenAITitle` are NOT removed.
- **`FunctionsToExport = '*'`** in `PowerGenAI.psd1` — removing Public files needs no manifest change.
- **Docs are out of scope** (handled in the follow-up doc sweep).
- **Lint:** `Invoke-ScriptAnalyzer -Path ./<file> -Settings ./PSScriptAnalyzerSettings.psd1` → 0 Errors.
- **One commit per task**, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
  `git add` all changed files (use `git rm` for deletions, `git mv` for renames); verify `git show --stat HEAD`.
- Run one test file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`

## File Structure

- `Private/ConvertTo-GenAISessionRecordFromConversation.ps1` (create) — pure: parsed conversation → session record.
- `Private/Invoke-GenAIConversationMigration.ps1` (create) — IO: import the store into the registry, rename the folder.
- `Public/Start-GenAIChat.ps1` (modify) — call the migration at startup; drop the dead `genAICurrentConversation` init.
- `Public/Get-GenAIDoctor.ps1` (modify) — replace the Conversations health line with a Sessions line.
- Delete: `Public/Save-GenAIConversation.ps1`, `Public/Import-GenAIConversation.ps1`, `Public/Resume-GenAIConversation.ps1`, `Public/Search-GenAIConversation.ps1`, `Public/Rename-GenAIConversation.ps1`.
- Tests: `tests/Private.ConversationMigration.Tests.ps1` (new, covers both helpers); delete `tests/Public.Conversations.Tests.ps1`, `tests/Public.Resume.Tests.ps1`; trim+rename `tests/Public.HistoryExport.Tests.ps1` → `tests/Public.Export.Tests.ps1`; trim `tests/Module.Tests.ps1`, `tests/Private.Roles.Tests.ps1`, `tests/Public.Doctor.Tests.ps1`; mock migration in `tests/Public.StartGenAIChat.Tests.ps1`.

---

### Task 1: `ConvertTo-GenAISessionRecordFromConversation` (pure converter)

**Files:**
- Create: `Private/ConvertTo-GenAISessionRecordFromConversation.ps1`
- Test: `tests/Private.ConversationMigration.Tests.ps1`

**Interfaces:**
- Consumes: `New-GenAISessionRecord -Name -WorkingDir [-Model] [-Role] -Now` (existing; returns `@{ Name; WorkingDir; Created; LastUsed; Pinned=$false; Model; Role; Provider; Messages=@() }`).
- Produces: `ConvertTo-GenAISessionRecordFromConversation -Conversation <object> -Name <string> -WorkingDir <string> [-Model <string>] -Now <string> -> <session record hashtable>` with `Messages` set from the conversation and `Role` from the saved role (or `''`). Handles the wrapper shape `@{ messages; role }` and a legacy bare array of `@{ role; content }`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ConversationMigration.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'ConvertTo-GenAISessionRecordFromConversation' {
    It 'maps the wrapper shape (messages + role) to a session record' {
        InModuleScope PowerGenAI {
            $conv = '{"messages":[{"role":"user","content":"q"},{"role":"assistant","content":"a"}],"role":"ops-analyst"}' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 'acme' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-01T00:00:00'
            $rec.Name | Should -Be 'acme'
            $rec.WorkingDir | Should -Be 'C:\w'
            $rec.Model | Should -Be 'm'
            $rec.Role | Should -Be 'ops-analyst'
            $rec.Created | Should -Be '2026-06-01T00:00:00'
            $rec.LastUsed | Should -Be '2026-06-01T00:00:00'
            $rec.Pinned | Should -BeFalse
            @($rec.Messages).Count | Should -Be 2
            $rec.Messages[0].role | Should -Be 'user'
            $rec.Messages[1].content | Should -Be 'a'
        }
    }
    It 'maps a legacy bare array (no role) to a record with empty Role' {
        InModuleScope PowerGenAI {
            $conv = '[{"role":"user","content":"q"},{"role":"assistant","content":"a"}]' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 'old' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-02T00:00:00'
            $rec.Role | Should -Be ''
            @($rec.Messages).Count | Should -Be 2
        }
    }
    It 'skips malformed message entries' {
        InModuleScope PowerGenAI {
            $conv = '{"messages":[{"role":"user","content":"q"},{"role":"user"},{"content":"x"}],"role":null}' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 'n' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-03T00:00:00'
            @($rec.Messages).Count | Should -Be 1
            $rec.Role | Should -Be ''
        }
    }
    It 'tolerates a single-element bare array (PS unwraps it)' {
        InModuleScope PowerGenAI {
            $conv = '[{"role":"user","content":"only"}]' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 's' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-04T00:00:00'
            @($rec.Messages).Count | Should -Be 1
            $rec.Messages[0].content | Should -Be 'only'
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** ("term 'ConvertTo-GenAISessionRecordFromConversation' is not recognized").

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ConversationMigration.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Implement**

```powershell
# Private/ConvertTo-GenAISessionRecordFromConversation.ps1
function ConvertTo-GenAISessionRecordFromConversation {
    <#
    .SYNOPSIS
        Converts a parsed saved conversation into a session record (for one-time migration).
    .DESCRIPTION
        Pure. Accepts either the wrapper shape (@{ messages = @(...); role = '<name>' }) or a legacy
        bare array of @{ role; content }. Normalizes the messages (keeping only entries with a role and
        non-null content as @{ role = [string]; content = [string] }), extracts the saved role name when
        present, and builds a New-GenAISessionRecord-shaped hashtable with Messages populated and
        Created/LastUsed set from -Now (the caller passes the source file's mtime, so this stays pure).
    .PARAMETER Conversation
        The parsed JSON (from ConvertFrom-Json): wrapper object or bare array.
    .PARAMETER Name
        The session name to assign.
    .PARAMETER WorkingDir
        The working directory to bind (conversations have none; callers pass the launch cwd).
    .PARAMETER Model
        Model id for the record.
    .PARAMETER Now
        ISO-8601 timestamp for Created/LastUsed (the source file's mtime).
    .EXAMPLE
        ConvertTo-GenAISessionRecordFromConversation -Conversation $c -Name 'acme' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-01T00:00:00'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Conversation,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [string]$Model = '',
        [Parameter(Mandatory = $true)][string]$Now
    )

    $arr = @($Conversation)
    $role = ''
    # Wrapper shape: a single object exposing a 'messages' member.
    if ($arr.Count -eq 1 -and $arr[0] -and ($null -ne $arr[0].messages)) {
        $role = [string]$arr[0].role
        $arr = @($arr[0].messages)
    }
    $msgs = @()
    foreach ($m in $arr) {
        if ($m -and $m.role -and ($null -ne $m.content)) {
            $msgs += @{ role = [string]$m.role; content = [string]$m.content }
        }
    }
    $rec = New-GenAISessionRecord -Name $Name -WorkingDir $WorkingDir -Model $Model -Role $role -Now $Now
    $rec.Messages = $msgs
    return $rec
}
```

- [ ] **Step 4: Run → PASS** (4 tests). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/ConvertTo-GenAISessionRecordFromConversation.ps1 tests/Private.ConversationMigration.Tests.ps1
git commit -m "feat: pure converter from saved conversation to session record

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 2: `Invoke-GenAIConversationMigration` (idempotent orchestrator)

**Files:**
- Create: `Private/Invoke-GenAIConversationMigration.ps1`
- Test: `tests/Private.ConversationMigration.Tests.ps1` (APPEND a `Describe`)

**Interfaces:**
- Consumes: `ConvertTo-GenAISessionRecordFromConversation` (Task 1); `Get-GenAIConversationPath`, `Get-GenAISessionPath`, `ConvertTo-GenAISessionSafeName`, `Import-GenAISession`, `Save-GenAISession`, `Get-GenAIDefaultModel` (all existing).
- Produces: `Invoke-GenAIConversationMigration [-Root <string>] [-WorkingDir <string>] -> [int]` — imports every `*.json` under `-Root` (default `Get-GenAIConversationPath`) into the session registry (default `Get-GenAISessionPath`), collision-suffixing names, dating records from each file's mtime; renames `-Root` to a sibling `conversations.migrated` backup; returns the count migrated. Absent/empty dir → 0. Idempotent. Never throws.

- [ ] **Step 1: Write the failing test** (APPEND to `tests/Private.ConversationMigration.Tests.ps1`)

```powershell
Describe 'Invoke-GenAIConversationMigration' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:cvRoot = Join-Path $TestDrive ('conv-' + [Guid]::NewGuid().ToString('N'))
            $script:ssRoot = Join-Path $TestDrive ('sess-' + [Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $script:cvRoot -Force | Out-Null
            Mock Get-GenAISessionPath { $script:ssRoot }
        }
    }
    It 'imports each conversation as a session and renames the source folder' {
        InModuleScope PowerGenAI {
            '{"messages":[{"role":"user","content":"q"},{"role":"assistant","content":"a"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'acme.json') -Encoding UTF8
            '{"messages":[{"role":"user","content":"x"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'triage.json') -Encoding UTF8
            $n = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n | Should -Be 2
            $names = @(Get-GenAISessionList | ForEach-Object { $_.Name })
            $names | Should -Contain 'acme'
            $names | Should -Contain 'triage'
            Test-Path -LiteralPath $script:cvRoot | Should -BeFalse
            Test-Path -LiteralPath (Join-Path (Split-Path -Parent $script:cvRoot) 'conversations.migrated') | Should -BeTrue
        }
    }
    It 'suffixes a name that collides with an existing session' {
        InModuleScope PowerGenAI {
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'acme' -WorkingDir 'C:\x' -Model 'm' -Now '2026-06-01T00:00:00')
            '{"messages":[{"role":"user","content":"q"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'acme.json') -Encoding UTF8
            $n = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n | Should -Be 1
            @(Get-GenAISessionList | ForEach-Object { $_.Name }) | Should -Contain 'acme-2'
        }
    }
    It 'skips a corrupt file and still migrates the good ones' {
        InModuleScope PowerGenAI {
            'not valid json {' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'bad.json') -Encoding UTF8
            '{"messages":[{"role":"user","content":"q"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'good.json') -Encoding UTF8
            $n = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n | Should -Be 1
            @(Get-GenAISessionList | ForEach-Object { $_.Name }) | Should -Contain 'good'
        }
    }
    It 'returns 0 and does nothing when the dir is absent' {
        InModuleScope PowerGenAI {
            $n = Invoke-GenAIConversationMigration -Root (Join-Path $TestDrive 'nope') -WorkingDir 'C:\w'
            $n | Should -Be 0
        }
    }
    It 'is idempotent: a second run over the renamed dir migrates nothing' {
        InModuleScope PowerGenAI {
            '{"messages":[{"role":"user","content":"q"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'acme.json') -Encoding UTF8
            Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w' | Out-Null
            $n2 = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n2 | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run → FAIL** ("term 'Invoke-GenAIConversationMigration' is not recognized").

- [ ] **Step 3: Implement**

```powershell
# Private/Invoke-GenAIConversationMigration.ps1
function Invoke-GenAIConversationMigration {
    <#
    .SYNOPSIS
        One-time migration of saved conversations into the session registry.
    .DESCRIPTION
        If the conversations directory (-Root, default Get-GenAIConversationPath) has *.json files,
        imports each into the session registry: the session name is the file base name run through
        ConvertTo-GenAISessionSafeName and suffixed (-2, -3, ...) on collision with an existing session;
        the record is built by ConvertTo-GenAISessionRecordFromConversation with Created/LastUsed from the
        file's mtime, WorkingDir from -WorkingDir (default the current location), and the default model.
        Corrupt/unreadable files are skipped. After the pass the source dir is renamed to a sibling
        'conversations.migrated' (a retained backup + done-marker), making the operation idempotent: a
        later run finds no conversations dir and returns 0. Never throws; does not change live session
        state. Returns the number of conversations migrated.
    .PARAMETER Root
        The conversations directory; defaults to Get-GenAIConversationPath. (-Root is for tests.)
    .PARAMETER WorkingDir
        Working directory to bind to each migrated session; defaults to the current location.
    .EXAMPLE
        $migrated = Invoke-GenAIConversationMigration -WorkingDir (Get-Location).Path
    .NOTES
        PowerShell 7.6+. Private (not exported). IO; idempotent.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'One-time best-effort migration of per-user data; no destructive overwrite (originals are retained under conversations.migrated).')]
    [CmdletBinding()]
    param(
        [string]$Root,
        [string]$WorkingDir
    )

    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAIConversationPath }
    if ([string]::IsNullOrWhiteSpace($WorkingDir)) { $WorkingDir = (Get-Location).Path }
    if (-not (Test-Path -LiteralPath $Root)) { return 0 }

    $files = @(Get-ChildItem -LiteralPath $Root -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($files.Count -eq 0) { return 0 }

    $model = Get-GenAIDefaultModel
    $count = 0
    try {
        foreach ($f in $files) {
            try {
                $parsed = (Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8) | ConvertFrom-Json
                $base = $f.BaseName
                $name = ConvertTo-GenAISessionSafeName -Name $base
                $candidate = $name; $n = 2
                while (Import-GenAISession -Name $candidate) { $candidate = $name + '-' + $n; $n++ }
                $now = $f.LastWriteTime.ToString('o')
                $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $parsed -Name $candidate -WorkingDir $WorkingDir -Model $model -Now $now
                Save-GenAISession -Session $rec
                $count++
            } catch {
                Write-Verbose ("Skipping conversation '" + $f.Name + "': " + $_)
            }
        }
        # Done-marker + retained backup: rename the source dir to a sibling 'conversations.migrated'.
        $leaf = 'conversations.migrated'
        $dest = Join-Path (Split-Path -Parent $Root) $leaf
        if (Test-Path -LiteralPath $dest) { $leaf = $leaf + '-' + (Get-Date -Format 'yyyyMMddHHmmss') }
        Rename-Item -LiteralPath $Root -NewName $leaf -ErrorAction Stop
    } catch {
        Write-Verbose ("Conversation migration pass error: " + $_)
    }
    return $count
}
```

- [ ] **Step 4: Run → PASS** (the new Describe + the Task 1 Describe). Lint → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Private/Invoke-GenAIConversationMigration.ps1 tests/Private.ConversationMigration.Tests.ps1
git commit -m "feat: idempotent conversation-to-session migration

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 3: Remove the six deprecated commands + obsolete tests

**Files:**
- Delete: `Public/Save-GenAIConversation.ps1`, `Public/Import-GenAIConversation.ps1`, `Public/Resume-GenAIConversation.ps1`, `Public/Search-GenAIConversation.ps1`, `Public/Rename-GenAIConversation.ps1`
- Delete: `tests/Public.Conversations.Tests.ps1`, `tests/Public.Resume.Tests.ps1`
- Modify: `tests/Public.HistoryExport.Tests.ps1` (drop the `/history` Describe; `git mv` → `tests/Public.Export.Tests.ps1`)
- Modify: `tests/Module.Tests.ps1` (drop the `Conversation commands deprecated` Describe)
- Modify: `tests/Private.Roles.Tests.ps1` (drop the `save/load round-trips the active role` Describe)

**Interfaces:**
- Removes `/save`, `/load`, `/conversations`, `/resume`, `/history`, `/rename` and their backing functions. `/export` and the shared helpers (`Get-GenAIConversationPath`, `Get-GenAITitle`) remain. `FunctionsToExport='*'` → no manifest change.

- [ ] **Step 1: Delete the five command files.**

```bash
git rm Public/Save-GenAIConversation.ps1 Public/Import-GenAIConversation.ps1 Public/Resume-GenAIConversation.ps1 Public/Search-GenAIConversation.ps1 Public/Rename-GenAIConversation.ps1
```

- [ ] **Step 2: Delete the two fully-obsolete test files.**

```bash
git rm tests/Public.Conversations.Tests.ps1 tests/Public.Resume.Tests.ps1
```

- [ ] **Step 3: Trim `tests/Module.Tests.ps1`.** Remove the entire block (the preceding blank line plus the Describe):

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

- [ ] **Step 4: Trim `tests/Private.Roles.Tests.ps1`.** Remove the entire trailing block (the preceding blank line plus the Describe):

```powershell
Describe 'save/load round-trips the active role' {
    It 'persists the role name and restores it' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            Mock Get-GenAIConversationPath { $TD }
            Mock Write-Host { }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'q' }, @{ role = 'assistant'; content = 'a' })
            $script:genAIActiveRole = @{ Name = 'ops-analyst'; System = 'sys' }
            Save-GenAIConversation -CommandInput 'roletest'
            $script:genAIActiveRole = $null
            $script:genAIChatHistory = @()
            Mock Get-GenAIRole { @{ Name = 'ops-analyst'; Description = 'd'; System = 'sys' } }
            Import-GenAIConversation -CommandInput 'roletest'
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIActiveRole.Name | Should -Be 'ops-analyst'
        }
    }
}
```
(Role persistence across switches is already covered by the session tests; this conversation-based round-trip is obsolete.)

- [ ] **Step 5: Trim + rename `tests/Public.HistoryExport.Tests.ps1`.** Delete ONLY the `Describe 'Search-GenAIConversation (/history)' { ... }` block (from its `Describe` line up to — but not including — the next line `Describe 'Export-GenAIConversation defaults to the session dir' {`). Keep the other three Describes (`ConvertTo-GenAIMarkdownTranscript`, `Export-GenAIConversation (/export)`, `Export-GenAIConversation defaults to the session dir`). Then rename the file:

```bash
git mv tests/Public.HistoryExport.Tests.ps1 tests/Public.Export.Tests.ps1
```

- [ ] **Step 6: Verify the module loads and the full suite is green.**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; (Get-Command Save-GenAIConversation -ErrorAction SilentlyContinue) | Out-Null; if (Get-Command Save-GenAIConversation -ErrorAction SilentlyContinue) { 'STILL PRESENT' } else { 'removed ok' }"`
Expected: `removed ok` (and a clean import).

Run the full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"`
Expected: 0 failed. If any remaining test references a removed command/function (search the tests for `Save-GenAIConversation`, `Import-GenAIConversation`, `Resume-GenAIConversation`, `Search-GenAIConversation`, `Rename-GenAIConversation`, or typing `/save`/`/load`/`/resume`/`/history`/`/rename` through the dispatcher), fix that test (delete the obsolete case) and note it in the report. Report the passed count.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "feat: remove the deprecated conversation commands

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 4: Run the migration at startup

**Files:**
- Modify: `Public/Start-GenAIChat.ps1`
- Test: `tests/Public.StartGenAIChat.Tests.ps1` (mock the migration in every Describe's setup)

**Interfaces:**
- Consumes: `Invoke-GenAIConversationMigration` (Task 2).
- Produces: at startup, before the session-activation/picker block, `Start-GenAIChat` migrates the conversations store once and prints a one-line notice if any were migrated. The dead `$script:genAICurrentConversation` init is removed.

- [ ] **Step 1: Protect the existing Start-GenAIChat tests FIRST.** In `tests/Public.StartGenAIChat.Tests.ps1`, add this line immediately after EACH existing `Mock Get-GenAISessionPath { ... }` line (there are several, one per Describe's setup):

```powershell
            Mock Invoke-GenAIConversationMigration { 0 }
```
This is critical: without it, running `Start-GenAIChat` under test would invoke the real migration against the developer's real `%APPDATA%\PowerGenAI\conversations` and rename it. Mocking it to `0` makes startup migration inert in tests.

- [ ] **Step 2: Run the Start-GenAIChat tests to confirm they still pass with the mock in place.**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"`
Expected: PASS (the mock is currently unused but harmless; this confirms the mock lines are syntactically placed before the wiring lands).

- [ ] **Step 3: Add the migration call + remove the dead init.** In `Public/Start-GenAIChat.ps1`:

(a) Remove this line (and its inline comment), currently near the other `$script:*` session-state init:
```powershell
    $script:genAICurrentConversation = $null   # /save and /load set it; /rename uses it
```

(b) Find the session-activation block, which begins with the comment line `# Activate a session.` (it sets `$script:genAIActiveSession = $null` then `$sessList = @(Get-GenAISessionList)`). Immediately BEFORE that block, insert:
```powershell
    # One-time: migrate any legacy saved conversations into the session registry (idempotent;
    # renames conversations\ -> conversations.migrated\). Runs before session activation so migrated
    # sessions appear in the picker / most-recent resume.
    $migratedCount = Invoke-GenAIConversationMigration -WorkingDir (Get-Location).Path
    if ($migratedCount -gt 0) {
        Write-Host ("* Migrated " + $migratedCount + " saved conversation(s) into sessions.") -ForegroundColor DarkGray
    }

```

- [ ] **Step 4: Verify.**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed"` → 0 failed (migration is mocked, so it never touches the host).
Run the full suite: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed (report the count).
Lint `Public/Start-GenAIChat.ps1` → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Public/Start-GenAIChat.ps1 tests/Public.StartGenAIChat.Tests.ps1
git commit -m "feat: migrate saved conversations into sessions at startup

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

### Task 5: `/doctor` reports sessions instead of conversations

**Files:**
- Modify: `Public/Get-GenAIDoctor.ps1`
- Test: `tests/Public.Doctor.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAISessionList`, `Get-GenAISessionPath` (existing).
- Produces: a `[OK] Sessions: <N> (<dir>)` health line replacing the former Conversations-dir line.

- [ ] **Step 1: Update the doctor test.** In `tests/Public.Doctor.Tests.ps1`, find the assertion(s) about the Conversations directory line (it matches `Conversations` in a `Write-Host` parameter filter or output). Replace that test case with one asserting the Sessions line. Read the file to match its existing style; the replacement test should be:

```powershell
    It 'reports the session count' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-GenAISessionList { @(@{ Name = 'a' }, @{ Name = 'b' }) }
            Get-GenAIDoctor
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Sessions: 2' } -Times 1
        }
    }
```
Remove any existing `It` that asserts on the "Conversations dir" line. (If the Doctor tests share a `BeforeEach` that mocks other probes, keep it; only the conversations-specific assertion changes.)

- [ ] **Step 2: Run → FAIL** (no Sessions line yet).

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Doctor.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Replace the health line.** In `Public/Get-GenAIDoctor.ps1`, replace the conversations block (currently labeled `# 7. Conversations directory: existence + saved *.json count`, which computes `$convDir`/`$convExists`/`$convCount` and writes the `Conversations dir:` line) with:

```powershell
    # 7. Sessions registry: count of saved sessions
    $sessCount = @(Get-GenAISessionList).Count
    $sessDir = Get-GenAISessionPath
    Write-Host ("  [OK] Sessions: {0} ({1})" -f $sessCount, $sessDir) -ForegroundColor Green
```

Also update the CBH: in `.DESCRIPTION` change "the conversations directory (existence + saved *.json count)" to "the saved-session count", and in `.NOTES` change the `Get-GenAIConversationPath` helper reference to `Get-GenAISessionList, Get-GenAISessionPath`.

- [ ] **Step 4: Run → PASS** (the doctor test). Then the full suite once more:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"` → 0 failed.
Lint `Public/Get-GenAIDoctor.ps1` → 0 Errors.

- [ ] **Step 5: Commit**

```bash
git add Public/Get-GenAIDoctor.ps1 tests/Public.Doctor.Tests.ps1
git commit -m "feat: /doctor reports the session count instead of conversations

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
git show --stat HEAD
```

---

## Self-Review

**1. Spec coverage:**
- Pure converter (both shapes, mtime-dated, role) → Task 1. ✅
- Idempotent migration (collision-suffix, skip corrupt, rename backup, returns count) → Task 2. ✅
- Startup wiring before activation + remove `genAICurrentConversation` → Task 4. ✅
- Remove the six commands (+ obsolete tests; `/export` & helpers kept; `FunctionsToExport='*'` so no manifest change) → Task 3. ✅
- `/doctor` repointed to Sessions → Task 5. ✅
- Tests never touch real user data — startup migration mocked in Start-GenAIChat tests → Task 4 Step 1 (called out as critical). ✅
- Docs deferred to the sweep → not in this plan (by design). ✅
- Deploy boundary (Private + Public + startup; local IO only) → respected. ✅

**2. Placeholder scan:** No TBD/vague steps; every code step is complete. The test-trim steps quote the exact blocks to remove. ✅

**3. Type consistency:** `ConvertTo-GenAISessionRecordFromConversation -Conversation -Name -WorkingDir -Model -Now` is defined in Task 1 and called identically in Task 2. `Invoke-GenAIConversationMigration [-Root] [-WorkingDir] -> [int]` is defined in Task 2 and called (with `-WorkingDir`) in Task 4 and mocked (returning an int) in Task 4's tests. Record shape matches `New-GenAISessionRecord` (Messages set post-build). `Get-GenAISessionList`/`Get-GenAISessionPath`/`Save-GenAISession`/`Import-GenAISession`/`ConvertTo-GenAISessionSafeName` used with their existing signatures. ✅

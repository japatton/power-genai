# Save Auto-Naming + /rename Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/save` with no name auto-generates a concise title from the conversation via the fast
model (timestamp fallback); a new `/rename` command fixes a name after the fact.

**Architecture:** Two pure helpers (title-prompt builder + filename-token sanitizer) plus a
spinner-gated fast-model call (`Get-GenAIAutoTitle`) live in a new `Private/Get-GenAITitle.ps1`.
`Save-GenAIConversation` calls them on the no-name path (collision-safe, never clobbers).
`Import-GenAIConversation` and `Save-GenAIConversation` both record the current conversation name in
`$script:genAICurrentConversation`; `/rename` (new `Public/Rename-GenAIConversation.ps1`) moves that
file. Mirrors the `/compact` provider-agnostic + spinner pattern exactly.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Tests via pwsh only.

---

## Conventions for every task

- Files have UTF-8 BOMs — edit text only, never re-encode.
- Run the full suite under pwsh:
  `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"`
- Run a single file by swapping `-Path ./tests/<file>`.
- Lint baseline is 0 findings (all expected ones suppressed). Run:
  `pwsh -NoProfile -File ./build.ps1 -Task Lint`
- Reach module-private functions and inject mocks with `InModuleScope PowerGenAI`.
- Never hit the network or the real host. Mock `Invoke-GenAIBuildCall` for the title call.

---

### Task 1: Pure helpers — title prompt + filename token

**Files:**
- Create: `Private/Get-GenAITitle.ps1`
- Test: `tests/Private.Title.Tests.ps1`

- [ ] **Step 1: Write the failing tests**

Create `tests/Private.Title.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAITitleToken' {
    It 'lowercases and hyphenates a plain title' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text 'Firewall RDP Investigation' | Should -Be 'firewall-rdp-investigation'
        }
    }
    It 'strips wrapping quotes and a leading markdown marker' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text '## "Login Anomaly Review"' | Should -Be 'login-anomaly-review'
        }
    }
    It 'takes only the first non-blank line' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text "`n  Title Here `nignored second line" | Should -Be 'title-here'
        }
    }
    It 'removes unsafe characters and collapses separators' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text 'rdp / login: 99% !!!' | Should -Be 'rdp-login-99'
        }
    }
    It 'caps very long input' {
        InModuleScope PowerGenAI {
            $t = ConvertTo-GenAITitleToken -Text ('word ' * 40)
            $t.Length | Should -BeLessOrEqual 48
        }
    }
    It 'returns empty for blank or pure-garbage input' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text '' | Should -Be ''
            ConvertTo-GenAITitleToken -Text '!!! @@@ ###' | Should -Be ''
        }
    }
}

Describe 'Get-GenAITitleMessages' {
    It 'returns a system instruction plus a user transcript' {
        InModuleScope PowerGenAI {
            $m = Get-GenAITitleMessages -History @(@{ role = 'user'; content = 'hi there' })
            $m.Count | Should -Be 2
            $m[0].role | Should -Be 'system'
            $m[1].role | Should -Be 'user'
            $m[1].content | Should -Match 'hi there'
        }
    }
    It 'caps the transcript to the first six turns' {
        InModuleScope PowerGenAI {
            $hist = 1..10 | ForEach-Object { @{ role = 'user'; content = "turn$_" } }
            $m = Get-GenAITitleMessages -History $hist
            $m[1].content | Should -Match 'turn6'
            $m[1].content | Should -Not -Match 'turn7'
        }
    }
}
```

- [ ] **Step 2: Run to verify they fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Title.Tests.ps1 -Output Detailed"`
Expected: FAIL — `ConvertTo-GenAITitleToken` / `Get-GenAITitleMessages` not recognized.

- [ ] **Step 3: Implement the helpers**

Create `Private/Get-GenAITitle.ps1`:

```powershell
function Get-GenAITitleMessages {
    <#
    .SYNOPSIS
        Builds the request that asks the fast model for a short conversation title.
    .DESCRIPTION
        Pure. Returns an OpenAI-style messages array: a system instruction to produce a 3-6 word
        lowercase, filename-friendly title, plus a single user message holding a role-tagged
        transcript of the FIRST few turns (the opening exchange names the conversation). Each turn's
        content is truncated so a long first message cannot blow the budget.
    .PARAMETER History
        The conversation turns (@{ role; content }); only the first six are used.
    .EXAMPLE
        Get-GenAITitleMessages -History $script:genAIChatHistory
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns an OpenAI-style messages array; the plural matches the collection it builds.')]
    [CmdletBinding()]
    param($History = @())

    $instruction = "You name conversations. Read the start of a conversation and reply with a short, descriptive title of 3 to 6 words capturing its topic, suitable as a filename. Use lowercase words separated by spaces or hyphens. Output ONLY the title - no quotes, no punctuation beyond spaces and hyphens, no preamble."

    $turns = @($History)
    if ($turns.Count -gt 6) { $turns = $turns[0..5] }
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($m in $turns) {
        $c = [string]$m.content
        if ($c.Length -gt 400) { $c = $c.Substring(0, 400) }
        $parts.Add(("[" + $m.role + "] " + $c))
    }
    $transcript = $parts -join "`n"

    return @(
        @{ role = 'system'; content = $instruction },
        @{ role = 'user'; content = ("Give a title for this conversation:`n`n" + $transcript) }
    )
}

function ConvertTo-GenAITitleToken {
    <#
    .SYNOPSIS
        Sanitizes a model-produced title into a safe lowercase filename token.
    .DESCRIPTION
        Pure. Takes the first non-blank line, strips wrapping quotes/backticks and a leading markdown
        marker, lowercases, hyphenates whitespace, drops anything outside [a-z0-9._-], collapses
        repeated separators, trims them, and caps the length. Returns '' when nothing usable remains
        (the caller then falls back to a timestamp).
    .PARAMETER Text
        The raw model output.
    .EXAMPLE
        ConvertTo-GenAITitleToken -Text 'Firewall RDP Investigation'   # -> firewall-rdp-investigation
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Text = '')

    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }

    $line = ''
    foreach ($l in ($Text -split "`r?`n")) {
        if (-not [string]::IsNullOrWhiteSpace($l)) { $line = $l.Trim(); break }
    }
    if ([string]::IsNullOrWhiteSpace($line)) { return '' }

    $line = $line.Trim('"', "'", '`', ' ')
    $line = $line -replace '^#+\s*', ''
    $line = $line.ToLowerInvariant()
    $line = $line -replace '\s+', '-'
    $line = $line -replace '[^a-z0-9._-]', ''
    $line = $line -replace '[-_.]{2,}', '-'
    $line = $line.Trim('-', '_', '.')

    if ($line.Length -gt 48) {
        $line = $line.Substring(0, 48)
        $cut = $line.LastIndexOf('-')
        if ($cut -ge 20) { $line = $line.Substring(0, $cut) }
        $line = $line.Trim('-', '_', '.')
    }
    return $line
}
```

- [ ] **Step 4: Run to verify they pass**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Title.Tests.ps1 -Output Detailed"`
Expected: PASS (8 tests).

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITitle.ps1 tests/Private.Title.Tests.ps1
git commit -m "feat: title-prompt builder + filename-token sanitizer (pure)"
```

---

### Task 2: `Get-GenAIAutoTitle` — the spinner-gated fast-model call

**Files:**
- Modify: `Private/Get-GenAITitle.ps1` (append the function)
- Test: `tests/Private.Title.Tests.ps1` (add a Describe block)

- [ ] **Step 1: Write the failing tests**

Append to `tests/Private.Title.Tests.ps1`:

```powershell
Describe 'Get-GenAIAutoTitle' {
    It 'turns a model title into a token' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'Firewall RDP Investigation' }
            $h = @(@{ role = 'user'; content = 'my firewall blocks rdp' }, @{ role = 'assistant'; content = 'check rule X' })
            Get-GenAIAutoTitle -History $h | Should -Be 'firewall-rdp-investigation'
        }
    }
    It 'returns empty when the call throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'boom' }
            $h = @(@{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' })
            Get-GenAIAutoTitle -History $h | Should -Be ''
        }
    }
    It 'does not call the model when history is too short' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'should not run' }
            Get-GenAIAutoTitle -History @(@{ role = 'user'; content = 'hi' }) | Should -Be ''
            Should -Invoke Invoke-GenAIBuildCall -Times 0
        }
    }
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Title.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAIAutoTitle` not recognized.

- [ ] **Step 3: Implement**

Append to `Private/Get-GenAITitle.ps1`:

```powershell
function Get-GenAIAutoTitle {
    <#
    .SYNOPSIS
        Generates a filename token for a conversation via the fast model (timestamp fallback caller).
    .DESCRIPTION
        Returns a sanitized title token for the given history, or '' on any failure (so the caller
        falls back to a timestamp). History shorter than two turns returns '' without a call.
        Provider-agnostic (Invoke-GenAIBuildCall + Get-GenAIFastModel); spinner-gated in the TUI,
        mirroring /compact. Never throws.
    .PARAMETER History
        The conversation turns (@{ role; content }).
    .EXAMPLE
        $token = Get-GenAIAutoTitle -History $script:genAIChatHistory
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param($History = @())

    $turns = @($History)
    if ($turns.Count -lt 2) { return '' }

    $messages = Get-GenAITitleMessages -History $turns

    $spinner = $null
    if ($script:genAITuiActive -and $script:genAITuiState) {
        $spinner = Start-GenAISpinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3
    }
    $raw = $null
    try {
        $raw = Invoke-GenAIBuildCall -Messages $messages -Model (Get-GenAIFastModel) -Temperature 0.3 -MaxTokens 30
    } catch {
        return ''
    } finally {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3; $spinner = $null }
    }

    return (ConvertTo-GenAITitleToken -Text ([string]$raw))
}
```

- [ ] **Step 4: Run to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.Title.Tests.ps1 -Output Detailed"`
Expected: PASS (11 tests).

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAITitle.ps1 tests/Private.Title.Tests.ps1
git commit -m "feat: Get-GenAIAutoTitle - spinner-gated fast-model title call"
```

---

### Task 3: `/save` auto-names on the no-name path

**Files:**
- Modify: `Public/Save-GenAIConversation.ps1:27-45`
- Test: `tests/Public.Conversations.Tests.ps1`

- [ ] **Step 1: Write the failing tests**

Add these `It` blocks inside the existing `Describe 'Conversation save/load'` in
`tests/Public.Conversations.Tests.ps1`:

```powershell
    It 'auto-names a no-name save from the fast model' {
        $dir = Join-Path $TestDrive 'auto1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            Mock Invoke-GenAIBuildCall { 'Firewall RDP Investigation' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'rdp blocked' }, @{ role = 'assistant'; content = 'rule X' })
            Save-GenAIConversation -CommandInput ''
            (Test-Path (Join-Path $d 'firewall-rdp-investigation.json')) | Should -BeTrue
            $script:genAICurrentConversation | Should -Be 'firewall-rdp-investigation'
        }
    }

    It 'falls back to a timestamp when the title call fails' {
        $dir = Join-Path $TestDrive 'auto2'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            Mock Invoke-GenAIBuildCall { throw 'no gateway' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' })
            Save-GenAIConversation -CommandInput ''
            @(Get-ChildItem -LiteralPath $d -Filter 'session-*.json').Count | Should -Be 1
        }
    }

    It 'disambiguates an auto-name collision instead of clobbering' {
        $dir = Join-Path $TestDrive 'auto3'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            Mock Invoke-GenAIBuildCall { 'Login Anomaly' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' })
            Save-GenAIConversation -CommandInput ''
            Save-GenAIConversation -CommandInput ''
            (Test-Path (Join-Path $d 'login-anomaly.json'))   | Should -BeTrue
            (Test-Path (Join-Path $d 'login-anomaly-2.json')) | Should -BeTrue
        }
    }
```

- [ ] **Step 2: Run to verify they fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Conversations.Tests.ps1 -Output Detailed"`
Expected: FAIL — no auto-named file (the no-name path still writes `session-*`), and
`$script:genAICurrentConversation` unset.

- [ ] **Step 3: Implement**

In `Public/Save-GenAIConversation.ps1`, replace the block at lines 27-45 (from `$name =` through the
final `Write-Host ... Green`) with:

```powershell
    $name = ([string]$CommandInput).Trim()
    $autoNamed = $false
    if ([string]::IsNullOrWhiteSpace($name)) {
        $auto = Get-GenAIAutoTitle -History $hist
        if ([string]::IsNullOrWhiteSpace($auto)) {
            $name = 'session-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        } else {
            $name = $auto
            $autoNamed = $true
        }
    }
    $name = ($name -replace '[^\w\.-]', '_')

    $dir = Get-GenAIConversationPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $path = Join-Path $dir ($name + '.json')

    # Auto-named saves never clobber an existing file - disambiguate with -2, -3, ...
    if ($autoNamed -and (Test-Path -LiteralPath $path)) {
        $n = 2
        while (Test-Path -LiteralPath (Join-Path $dir ($name + '-' + $n + '.json'))) { $n++ }
        $name = $name + '-' + $n
        $path = Join-Path $dir ($name + '.json')
    }

    try {
        $payload = @{
            messages = $hist
            role     = $(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name } else { $null })
        }
        ($payload | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $path -Encoding UTF8
    } catch {
        Write-Host ("`n• Could not save: " + $_.Exception.Message + "`n") -ForegroundColor Red
        return
    }
    $script:genAICurrentConversation = $name
    if ($autoNamed) {
        Write-Host ("`n• Saved " + $hist.Count + " turns as '" + $name + "' to " + $path + "`n") -ForegroundColor Green
    } else {
        Write-Host ("`n• Saved " + $hist.Count + " turns to " + $path + "`n") -ForegroundColor Green
    }
```

- [ ] **Step 4: Run to verify the file passes (incl. existing round-trip/empty tests)**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Conversations.Tests.ps1 -Output Detailed"`
Expected: PASS — the existing `'rt'`/empty tests stay green (they save WITH a name / return early),
plus the three new tests.

- [ ] **Step 5: Commit**

```bash
git add Public/Save-GenAIConversation.ps1 tests/Public.Conversations.Tests.ps1
git commit -m "feat: /save auto-names the no-name path (timestamp fallback, collision-safe)"
```

---

### Task 4: `/load` records the current conversation name

**Files:**
- Modify: `Public/Import-GenAIConversation.ps1` (the success path, near line 69-81)
- Test: `tests/Public.Conversations.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Add inside `Describe 'Conversation save/load'`:

```powershell
    It 'records the current conversation name on load' {
        $dir = Join-Path $TestDrive 'cur1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAICurrentConversation = $null
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'mychat'
            $script:genAIChatHistory = @()
            Import-GenAIConversation -CommandInput 'mychat'
            $script:genAICurrentConversation | Should -Be 'mychat'
        }
    }
```

- [ ] **Step 2: Run to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Conversations.Tests.ps1 -Output Detailed"`
Expected: FAIL — `$script:genAICurrentConversation` is `$null` after load.
(Note: it would already be `'mychat'` from the save; the test sets it to `$null` only conceptually —
to make the test prove the LOAD sets it, change the save line to a DIFFERENT name. Use this body
instead so the assertion is meaningful:)

```powershell
    It 'records the current conversation name on load' {
        $dir = Join-Path $TestDrive 'cur1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'mychat'
            $script:genAICurrentConversation = 'something-else'
            Import-GenAIConversation -CommandInput 'mychat'
            $script:genAICurrentConversation | Should -Be 'mychat'
        }
    }
```

- [ ] **Step 3: Implement**

In `Public/Import-GenAIConversation.ps1`, set the current name on the success path. Right before the
final success `Write-Host ("... Loaded ...")` line (currently line 81), add:

```powershell
    $script:genAICurrentConversation = $safe
```

(`$safe` is the sanitized token computed at line 41 — already in scope.)

- [ ] **Step 4: Run to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Conversations.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Public/Import-GenAIConversation.ps1 tests/Public.Conversations.Tests.ps1
git commit -m "feat: /load records the current conversation name for /rename"
```

---

### Task 5: `/rename` command

**Files:**
- Create: `Public/Rename-GenAIConversation.ps1`
- Test: `tests/Public.Conversations.Tests.ps1` (new Describe)

- [ ] **Step 1: Write the failing tests**

Append a new `Describe` to `tests/Public.Conversations.Tests.ps1`:

```powershell
Describe 'Conversation rename' {
    It 'renames the current conversation file' {
        $dir = Join-Path $TestDrive 'ren1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'oldname'
            Rename-GenAIConversation -CommandInput 'newname'
            (Test-Path (Join-Path $d 'oldname.json')) | Should -BeFalse
            (Test-Path (Join-Path $d 'newname.json')) | Should -BeTrue
            $script:genAICurrentConversation | Should -Be 'newname'
        }
    }
    It 'reports when there is nothing to rename' {
        InModuleScope PowerGenAI {
            $script:genAICurrentConversation = $null
            { Rename-GenAIConversation -CommandInput 'x' } | Should -Not -Throw
        }
    }
    It 'refuses to clobber an existing conversation' {
        $dir = Join-Path $TestDrive 'ren2'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'taken'
            Save-GenAIConversation -CommandInput 'current'   # current = 'current'
            Rename-GenAIConversation -CommandInput 'taken'
            (Test-Path (Join-Path $d 'current.json')) | Should -BeTrue   # unchanged
            (Test-Path (Join-Path $d 'taken.json'))   | Should -BeTrue
            $script:genAICurrentConversation | Should -Be 'current'
        }
    }
    It 'registers /rename' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('rename') | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run to verify they fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Conversations.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Rename-GenAIConversation` not recognized; `rename` not registered.

- [ ] **Step 3: Implement**

Create `Public/Rename-GenAIConversation.ps1`:

```powershell
function Rename-GenAIConversation {
    <#
    .SYNOPSIS
        Renames the current saved conversation file (the /rename command).
    .DESCRIPTION
        Renames the conversation most recently saved or loaded this session (tracked in
        $script:genAICurrentConversation) to a new name. Refuses to overwrite an existing file and
        reports a clear notice when there is nothing to rename. Local only - no gateway call.
    .PARAMETER CommandInput
        The new name for the current conversation.
    .EXAMPLE
        /rename incident-triage
    .NOTES
        PowerShell 7.6+. Registered as /rename (Type 'Action').
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    if ([string]::IsNullOrWhiteSpace($script:genAICurrentConversation)) {
        Write-Host "`n• Nothing to rename yet - /save or /load a conversation first.`n" -ForegroundColor Yellow
        return
    }
    $new = ([string]$CommandInput).Trim()
    if ([string]::IsNullOrWhiteSpace($new)) {
        Write-Host "`n• Usage: /rename <newname>`n" -ForegroundColor Yellow
        return
    }
    $newToken = ($new -replace '[^\w\.-]', '_')

    $dir = Get-GenAIConversationPath
    $current = [string]$script:genAICurrentConversation
    $old = Join-Path $dir ($current + '.json')
    $dest = Join-Path $dir ($newToken + '.json')

    if (-not (Test-Path -LiteralPath $old)) {
        Write-Host "`n• The current conversation file is gone; nothing to rename.`n" -ForegroundColor Red
        return
    }
    if ($newToken -eq $current) {
        Write-Host ("`n• Already named '" + $current + "'.`n") -ForegroundColor Yellow
        return
    }
    if (Test-Path -LiteralPath $dest) {
        Write-Host ("`n• A conversation named '" + $newToken + "' already exists; pick another name.`n") -ForegroundColor Red
        return
    }
    try {
        Move-Item -LiteralPath $old -Destination $dest -ErrorAction Stop
    } catch {
        Write-Host ("`n• Could not rename: " + $_.Exception.Message + "`n") -ForegroundColor Red
        return
    }
    $script:genAICurrentConversation = $newToken
    Write-Host ("`n• Renamed to '" + $newToken + "'.`n") -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'rename' -Description 'Rename the current saved conversation (/rename <newname>)' -Type 'Action' -Action {
    param($CommandInput)
    Rename-GenAIConversation -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Conversations.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Public/Rename-GenAIConversation.ps1 tests/Public.Conversations.Tests.ps1
git commit -m "feat: /rename - rename the current saved conversation"
```

---

### Task 6: Initialize the session-state variable

**Files:**
- Modify: `Public/Start-GenAIChat.ps1` (after line ~58, the shared init before the TUI branch)

- [ ] **Step 1: Implement**

In `Public/Start-GenAIChat.ps1`, immediately after the line
`$script:genAIInteractiveCommands = @('buildfeature')` (currently line 58), add:

```powershell
    $script:genAICurrentConversation = $null   # /save and /load set it; /rename uses it
```

This sits in the shared region BEFORE the `if ($useTui)` branch, so both TUI and classic reset it.

- [ ] **Step 2: Verify the module still imports + full suite green**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"`
Expected: PASS — full suite (existing total + the new tests), no errors.

- [ ] **Step 3: Commit**

```bash
git add Public/Start-GenAIChat.ps1
git commit -m "feat: init genAICurrentConversation in shared session state"
```

---

### Task 7: Docs + final lint/test gate

**Files:**
- Modify: `CLAUDE.md` (the Public commands bullet)

- [ ] **Step 1: Update CLAUDE.md**

In the `Public/` architecture bullet, where it lists `/save`/`/load`/`/conversations`, note the
auto-naming and add `/rename`. Find the sentence:

`/save`/`/load`/`/conversations` persist and restore a chat;

and change it to:

`/save`/`/load`/`/conversations` persist and restore a chat (`/save` with no name auto-titles via the fast model; `/rename` renames the current save);

- [ ] **Step 2: Run lint — confirm the 0-finding baseline holds**

Run: `pwsh -NoProfile -File ./build.ps1 -Task Lint`
Expected: 0 findings. The only new suppression is `PSUseSingularNouns` on `Get-GenAITitleMessages`
(already added in Task 1, mirroring `Get-GenAICompactionMessages`). If PSScriptAnalyzer reports any
NEW finding, suppress it inline with a justification (matching the repo's existing pattern) to keep
the clean baseline.

- [ ] **Step 3: Run the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests -Output Detailed"`
Expected: PASS — all tests green (prior total + 8 + 3 + 3 + 1 + 4 = prior + 19 new).

- [ ] **Step 4: Commit**

```bash
git add CLAUDE.md
git commit -m "docs: note /save auto-naming and /rename in CLAUDE.md"
```

---

## Self-Review (completed by plan author)

- **Spec coverage:** title prompt + token sanitizer (Task 1), spinner-gated fast call with
  short-history + failure fallback (Task 2), no-name auto-naming + collision-safety + current-name
  tracking + success line (Task 3), load sets current name (Task 4), `/rename` with all guard
  branches (Task 5), session init (Task 6), docs + lint/test gate (Task 7). All spec sections mapped.
- **Placeholder scan:** none — every code/test step is complete.
- **Type consistency:** `Get-GenAITitleMessages`, `ConvertTo-GenAITitleToken`, `Get-GenAIAutoTitle`,
  `Rename-GenAIConversation`, `$script:genAICurrentConversation`, `$autoNamed`, `$newToken` used
  consistently across tasks. `$safe` referenced in Task 4 is the existing variable at
  `Import-GenAIConversation.ps1:41`.
- **Lint:** the one expected new finding (`PSUseSingularNouns` on the messages builder) is suppressed
  at its declaration in Task 1; Task 7 verifies the baseline.

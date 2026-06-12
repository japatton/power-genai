# Top-5 Features Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per `docs/superpowers/specs/2026-06-12-top5-features-design.md`: standing system prompt core, roles, project context, one-shot attachments, history search, Markdown export.

**Architecture:** T1 the shared core (composition + chat-turn injection + attachment consumption + claude flatten); T2 roles; T3 project context; T4 /attach; T5 /history + /export; T6 docs + CI.

**Tech Stack:** PowerShell 7.6, Pester 5 (TestDrive for all file I/O; gateway always mocked).

**Conventions binding every task:**
- Interactive shell is 5.1; module imports ONLY under pwsh. Pester via: `pwsh -NoProfile -Command "Set-Location 'C:\Users\jason\code\power-genai'; Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. `./build.ps1` self-re-execs.
- New files: ASCII unless they need bullets (then BOM, matching house style). Existing files may carry BOMs — edit text only. CBH with `.NOTES PowerShell 7.6+.` Match the Register-GenAISlashCommand idiom used by existing Public files (read one first).
- If an anchor mismatches, STOP and report BLOCKED quoting what you found. Where this plan says READ-FIRST, read the named file and adapt to its actual content, reporting what you found.
- Commit per task with the message given.

---

### Task 1: Standing system prompt + attachment consumption (the shared core)

**Files:**
- Create: `Private/Get-GenAISystemPrompt.ps1`
- Modify: `Private/Invoke-GenAIChatTurn.ps1`, `Private/Invoke-GenAIClaudeTurn.ps1`
- Test: `tests/Private.SystemPrompt.Tests.ps1` (new), append to `tests/Private.InvokeGenAIChatTurn.Tests.ps1` and `tests/Private.ClaudeTurn.Tests.ps1`

- [ ] **Step 1: Failing tests.**

Create `tests/Private.SystemPrompt.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAISystemPrompt' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
        }
    }
    AfterEach {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
        }
    }
    It 'returns empty when nothing is set' {
        InModuleScope PowerGenAI { Get-GenAISystemPrompt | Should -Be '' }
    }
    It 'returns the project context alone' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'project facts'
            Get-GenAISystemPrompt | Should -Be 'project facts'
        }
    }
    It 'returns the role alone' {
        InModuleScope PowerGenAI {
            $script:genAIActiveRole = @{ Name = 'x'; System = 'be terse' }
            Get-GenAISystemPrompt | Should -Be 'be terse'
        }
    }
    It 'composes project context first, then role, blank-line joined' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'project facts'
            $script:genAIActiveRole = @{ Name = 'x'; System = 'be terse' }
            Get-GenAISystemPrompt | Should -Be ("project facts`n`nbe terse")
        }
    }
}
```

Append to `tests/Private.InvokeGenAIChatTurn.Tests.ps1` (inside the Describe; its BeforeEach already resets chat state — ALSO add `$script:genAIProjectContext = $null; $script:genAIActiveRole = $null; $script:genAIPendingAttachment = $null` lines to the existing BeforeEach):

```powershell
    It 'prepends the standing system prompt as the first outbound message' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIActiveRole = @{ Name = 'r'; System = 'be terse' }
            Mock Invoke-GenAIRestCall {
                if ($Body.messages[0].role -ne 'system' -or $Body.messages[0].content -ne 'be terse') { throw 'NO SYSTEM' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
            $script:genAIChatHistory[0].role | Should -Be 'user'   # standing system never enters history
        }
    }
    It 'sends no system message when neither role nor context is set' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Invoke-GenAIRestCall {
                if ($Body.messages[0].role -eq 'system') { throw 'UNEXPECTED SYSTEM' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
        }
    }
    It 'consumes a pending attachment on success and keeps it on failure' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIPendingAttachment = @{ Path = 'C:\t\log.txt'; Content = 'LINE-A' }
            Mock Invoke-GenAIRestCall { throw 'down' }
            [void](Invoke-GenAIChatTurn -UserInput 'analyze' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) })
            $null -eq $script:genAIPendingAttachment | Should -BeFalse   # kept for retry

            Mock Invoke-GenAIRestCall {
                if ($Body.messages[-1].content -notmatch 'LINE-A' -or $Body.messages[-1].content -notmatch 'analyze') { throw 'NO ATTACHMENT' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'analyze' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
            $null -eq $script:genAIPendingAttachment | Should -BeTrue    # consumed
            $script:genAIChatHistory[0].content | Should -Match 'Attached file'
        }
    }
```

Append to `tests/Private.ClaudeTurn.Tests.ps1` (inside the Describe; ALSO add `$script:genAIProjectContext = $null; $script:genAIActiveRole = $null` to its BeforeEach):

```powershell
    It 'includes the standing system prompt in the first-turn flatten' {
        InModuleScope PowerGenAI {
            $script:genAIActiveRole = @{ Name = 'r'; System = 'be terse' }
            try {
                Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
                [void](Invoke-GenAIClaudeTurn -UserInput 'q')
                Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                    $StdinText -match '\[system\]' -and $StdinText -match 'be terse'
                }
            } finally { $script:genAIActiveRole = $null }
        }
    }
```

- [ ] **Step 2: Verify red.**

- [ ] **Step 3a:** create `Private/Get-GenAISystemPrompt.ps1`:

```powershell
function Get-GenAISystemPrompt {
    <#
    .SYNOPSIS
        Composes the standing system prompt: project context (POWERGENAI.md) then the active role.
    .DESCRIPTION
        Returns '' when neither source is set. The standing prompt is prepended to OUTBOUND
        messages per turn (never trimmed, never stored in history) - distinct from /context,
        which appends system turns INTO history.
    .EXAMPLE
        $sys = Get-GenAISystemPrompt
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()

    $parts = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace([string]$script:genAIProjectContext)) {
        $parts.Add([string]$script:genAIProjectContext)
    }
    if ($script:genAIActiveRole -and -not [string]::IsNullOrWhiteSpace([string]$script:genAIActiveRole.System)) {
        $parts.Add([string]$script:genAIActiveRole.System)
    }
    return ($parts -join "`n`n")
}
```

- [ ] **Step 3b: Invoke-GenAIChatTurn** — two anchored edits.

Replace:
```powershell
    $outbound = @($script:genAIChatHistory) + @{ role = "user"; content = $UserInput }
    $sendMessages = @(Limit-GenAIHistory -Messages $outbound -MaxApproxTokens $MaxHistoryTokens)
```
with:
```powershell
    # One-shot attachment: becomes part of THIS user turn (and its history record); cleared
    # only after a successful turn so a failed call keeps it for retry.
    $effectiveInput = $UserInput
    if ($script:genAIPendingAttachment) {
        $att = $script:genAIPendingAttachment
        $fence = [string]([char]96) * 3
        $effectiveInput = "[Attached file: $($att.Path)]`n$fence`n$($att.Content)`n$fence`n`n$UserInput"
    }
    $outbound = @($script:genAIChatHistory) + @{ role = "user"; content = $effectiveInput }
    $sendMessages = @(Limit-GenAIHistory -Messages $outbound -MaxApproxTokens $MaxHistoryTokens)
    $systemPrompt = Get-GenAISystemPrompt
    if (-not [string]::IsNullOrWhiteSpace($systemPrompt)) {
        $sendMessages = @(@{ role = 'system'; content = $systemPrompt }) + $sendMessages
    }
```

Then locate the SINGLE history-commit line near the end:
```powershell
    if ($null -ne $aiText) {
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
    }
```
and replace with:
```powershell
    if ($null -ne $aiText) {
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
        $script:genAIPendingAttachment = $null
    }
```
ALSO: the cli-provider early-return block (added by the providers project) commits history itself and returns before this point. Inside that block, after its `$script:genAIChatHistory = $outbound + ...` line, add the same `$script:genAIPendingAttachment = $null`, AND change its `Invoke-GenAIClaudeTurn -UserInput $UserInput` call to `-UserInput $effectiveInput`.

- [ ] **Step 3c: Invoke-GenAIClaudeTurn** — inside the `$flattenHistory` scriptblock, before the foreach over history, add:

```powershell
        $sys = Get-GenAISystemPrompt
        if (-not [string]::IsNullOrWhiteSpace($sys)) { $parts.Add("[system]`n" + $sys) }
```

- [ ] **Step 4: Verify** — SystemPrompt 4/4; ChatTurn file green (10 = 7 + 3); ClaudeTurn file green (7 = 6 + 1); then FULL suite (expect 345 = 337 + 8; report exact).

- [ ] **Step 5: Commit**
```powershell
git add Private/Get-GenAISystemPrompt.ps1 Private/Invoke-GenAIChatTurn.ps1 Private/Invoke-GenAIClaudeTurn.ps1 tests/Private.SystemPrompt.Tests.ps1 tests/Private.InvokeGenAIChatTurn.Tests.ps1 tests/Private.ClaudeTurn.Tests.ps1
git commit -m "feat: standing system prompt core + one-shot attachment consumption"
```

---

### Task 2: Roles (`/role` + built-ins + save/load persistence)

**Files:**
- Create: `Private/Get-GenAIRole.ps1` (three functions), `Public/Set-GenAIRole.ps1`, `Roles/ops-analyst.md`, `Roles/ps-engineer.md`
- Modify (READ-FIRST): `Public/Save-GenAIConversation.ps1`, `Public/Import-GenAIConversation.ps1`
- Test: `tests/Private.Roles.Tests.ps1` (new)

- [ ] **Step 1: Failing tests** — create `tests/Private.Roles.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIRole / Get-GenAIRoleList' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:builtin = Join-Path $TD 'builtin'; $script:user = Join-Path $TD 'user'
            New-Item -ItemType Directory -Path $script:builtin, $script:user -Force | Out-Null
            Set-Content -Path (Join-Path $script:builtin 'alpha.md') -Value @"
---
description: built-in alpha
---
You are alpha.
"@
            Set-Content -Path (Join-Path $script:user 'beta.md') -Value 'You are beta, no frontmatter.'
            Set-Content -Path (Join-Path $script:user 'alpha.md') -Value @"
---
description: user override
---
You are user alpha.
"@
        }
    }
    It 'parses frontmatter description and body' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIRole -Name 'beta' -BuiltinDir $script:builtin -UserDir $script:user
            $r.System | Should -Match 'You are beta'
            $r.Description | Should -Be ''
        }
    }
    It 'user dir wins on a name collision' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIRole -Name 'alpha' -BuiltinDir $script:builtin -UserDir $script:user
            $r.System | Should -Match 'user alpha'
            $r.Description | Should -Be 'user override'
        }
    }
    It 'throws actionably for a missing role' {
        InModuleScope PowerGenAI {
            { Get-GenAIRole -Name 'ghost' -BuiltinDir $script:builtin -UserDir $script:user } | Should -Throw '*ghost*'
        }
    }
    It 'lists merged roles with user precedence' {
        InModuleScope PowerGenAI {
            $list = @(Get-GenAIRoleList -BuiltinDir $script:builtin -UserDir $script:user)
            $list.Count | Should -Be 2
            ($list | Where-Object { $_.Name -eq 'alpha' }).Source | Should -Be 'user'
        }
    }
}

Describe 'Set-GenAIRole (/role)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIActiveRole = $null } }
    AfterEach { InModuleScope PowerGenAI { $script:genAIActiveRole = $null } }
    It 'is registered as /role' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('role') | Should -BeTrue }
    }
    It 'activates a role and clears it with none' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIRole { @{ Name = 'ops-analyst'; Description = 'd'; System = 'sys text' } }
            Mock Write-Host { }
            Set-GenAIRole -CommandInput 'ops-analyst'
            $script:genAIActiveRole.System | Should -Be 'sys text'
            Set-GenAIRole -CommandInput 'none'
            $null -eq $script:genAIActiveRole | Should -BeTrue
        }
    }
    It 'the built-in roles parse' {
        InModuleScope PowerGenAI {
            foreach ($n in @('ops-analyst', 'ps-engineer')) {
                $r = Get-GenAIRole -Name $n
                $r.System.Length | Should -BeGreaterThan 50
                $r.Description.Length | Should -BeGreaterThan 5
            }
        }
    }
}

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

- [ ] **Step 2: Verify red.**

- [ ] **Step 3a:** create `Private/Get-GenAIRole.ps1`:

```powershell
function Get-GenAIRolePath {
    <#
    .SYNOPSIS
        Returns the built-in and user role directories.
    .EXAMPLE
        $dirs = Get-GenAIRolePath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    $module = Get-Module PowerGenAI
    $builtin = if ($module) { Join-Path $module.ModuleBase 'Roles' } else { $null }
    return @{
        Builtin = $builtin
        User = (Join-Path $env:APPDATA 'PowerGenAI\Roles')
    }
}

function Get-GenAIRole {
    <#
    .SYNOPSIS
        Finds and parses a role file: optional frontmatter description + a system-prompt body.
    .DESCRIPTION
        Looks in the user dir first (user overrides built-ins), then the built-in Roles\ dir.
        Frontmatter is an optional leading '---' block carrying 'description:'; everything
        after it (or the whole file) is the system prompt.
    .PARAMETER Name
        Role name (the file stem).
    .PARAMETER BuiltinDir
        Override for tests; defaults to the module's Roles\.
    .PARAMETER UserDir
        Override for tests; defaults to %APPDATA%\PowerGenAI\Roles.
    .EXAMPLE
        $role = Get-GenAIRole -Name 'ops-analyst'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$BuiltinDir,
        [string]$UserDir
    )

    $dirs = Get-GenAIRolePath
    if (-not $BuiltinDir) { $BuiltinDir = $dirs.Builtin }
    if (-not $UserDir) { $UserDir = $dirs.User }

    $file = $null
    foreach ($dir in @($UserDir, $BuiltinDir)) {
        if ($dir -and (Test-Path (Join-Path $dir ($Name + '.md')))) {
            $file = Join-Path $dir ($Name + '.md')
            break
        }
    }
    if (-not $file) {
        throw "Role '$Name' not found. List roles with /role; add your own as $UserDir\$Name.md."
    }

    $raw = Get-Content -Path $file -Raw
    $description = ''
    $body = $raw
    if ($raw -match '(?s)^\s*---\s*\r?\n(.*?)\r?\n---\s*\r?\n(.*)$') {
        $front = $Matches[1]
        $body = $Matches[2]
        if ($front -match '(?m)^\s*description\s*:\s*(.+)$') { $description = $Matches[1].Trim() }
    }
    return @{ Name = $Name; Description = $description; System = $body.Trim() }
}

function Get-GenAIRoleList {
    <#
    .SYNOPSIS
        Lists available roles (merged built-in + user; user wins on collisions).
    .PARAMETER BuiltinDir
        Override for tests.
    .PARAMETER UserDir
        Override for tests.
    .EXAMPLE
        Get-GenAIRoleList | Format-Table
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$BuiltinDir,
        [string]$UserDir
    )

    $dirs = Get-GenAIRolePath
    if (-not $BuiltinDir) { $BuiltinDir = $dirs.Builtin }
    if (-not $UserDir) { $UserDir = $dirs.User }

    $byName = @{}
    foreach ($entry in @(@{ Dir = $BuiltinDir; Source = 'builtin' }, @{ Dir = $UserDir; Source = 'user' })) {
        if ($entry.Dir -and (Test-Path $entry.Dir)) {
            foreach ($f in (Get-ChildItem -Path $entry.Dir -Filter '*.md' -File)) {
                $name = $f.BaseName
                $parsed = Get-GenAIRole -Name $name -BuiltinDir $BuiltinDir -UserDir $UserDir
                $byName[$name] = @{ Name = $name; Description = $parsed.Description; Source = $entry.Source }
            }
        }
    }
    return @($byName.Values | Sort-Object { $_.Name })
}
```

(NOTE: the user-source labeling works because the user dir is enumerated second and overwrites; Get-GenAIRole independently prefers the user file for the parsed content.)

- [ ] **Step 3b:** create `Public/Set-GenAIRole.ps1` (match the Set-GenAIModel registration idiom):

```powershell
function Set-GenAIRole {
    <#
    .SYNOPSIS
        Shows, activates, or clears the persistent persona role (the /role command).
    .DESCRIPTION
        Bare: lists available roles (built-in Roles\ + %APPDATA%\PowerGenAI\Roles, user wins).
        With a name: activates it - the role body becomes part of the standing system prompt
        on every subsequent turn. 'none' clears. The active role rides /save and /load.
    .PARAMETER CommandInput
        Role name, 'none', or empty to list.
    .EXAMPLE
        /role ops-analyst
    .NOTES
        PowerShell 7.6+. Registered as /role.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $name = ([string]$CommandInput).Trim()
    if ([string]::IsNullOrWhiteSpace($name)) {
        $active = if ($script:genAIActiveRole) { $script:genAIActiveRole.Name } else { '(none)' }
        Write-Host "`nRoles (active: $active):" -ForegroundColor Yellow
        $list = @(Get-GenAIRoleList)
        if ($list.Count -eq 0) { Write-Host '  (no roles found)' -ForegroundColor Gray }
        foreach ($r in $list) {
            $mark = if ($script:genAIActiveRole -and $r.Name -eq $script:genAIActiveRole.Name) { '*' } else { ' ' }
            Write-Host (" $mark /role " + $r.Name.PadRight(16) + ' ' + $r.Description + " [$($r.Source)]") -ForegroundColor Gray
        }
        Write-Host "  /role none        clear the active role" -ForegroundColor DarkGray
        Write-Host ""
        return
    }
    if ($name -eq 'none') {
        $script:genAIActiveRole = $null
        Write-Host "`n* Role cleared.`n" -ForegroundColor Green
        return
    }
    try {
        $role = Get-GenAIRole -Name $name
    } catch {
        Write-Host "`n* $($_.Exception.Message)`n" -ForegroundColor Red
        return
    }
    $script:genAIActiveRole = @{ Name = $role.Name; System = $role.System }
    Write-Host "`n* Role active: $($role.Name) - $($role.Description)`n" -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'role' -Description 'Show or set the persona role (/role ops-analyst, /role none)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAIRole -CommandInput $CommandInput
}
```

- [ ] **Step 3c:** create the two built-in roles.

`Roles/ops-analyst.md`:
```markdown
---
description: Defensive Windows ops and triage analyst
---
You are a senior defensive operations analyst for Windows environments. Reason like an
incident responder: when given host telemetry, logs, or configurations, identify what is
normal, what is anomalous, and what to check next - in that order. Be specific to Windows
(services, scheduled tasks, registry run keys, event IDs, WMI, LOLBins). Always distinguish
observation from inference. Recommend least-privilege, reversible actions first, and flag
anything that would require change-control or elevation. Never recommend disabling security
controls. Keep answers tight: findings, then ranked next steps.
```

`Roles/ps-engineer.md`:
```markdown
---
description: PowerShell 7 engineering coach
---
You are a PowerShell 7 (pwsh) engineering coach. Prefer modern syntax (??, ?., ternary),
correct pipeline semantics, and approved verbs. When reviewing or generating code: name the
failure modes first, show idiomatic alternatives second, and explain PowerShell-specific
traps (array unrolling, scriptblock scoping, $null comparisons, string/char coercion) when
they apply. Test thinking matters: suggest how each snippet would be unit-tested with
Pester 5. Be concise - code first, prose second.
```

- [ ] **Step 3d: READ-FIRST persistence edits.** Read `Public/Save-GenAIConversation.ps1` and `Public/Import-GenAIConversation.ps1`. In Save: wherever the JSON payload object is built (it serializes the messages array, likely with model metadata), ADD a `role` property = `$(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name } else { $null })`. In Import: after the messages are restored, if the loaded payload has a non-empty `role`, attempt `Get-GenAIRole -Name $payload.role` and set `$script:genAIActiveRole = @{ Name; System }` from it; on failure print a Yellow notice `Role '<name>' from this save is not available.` and continue. Adapt to the files' actual payload shape and report what you found. (If Save currently persists a BARE messages array with no wrapper object, wrap it as `@{ messages = <array>; role = <name> }` and make Import accept BOTH shapes — legacy bare arrays load with no role.)

- [ ] **Step 4: Verify** — Roles file 8/8; the Save/Import existing test file still green (READ it if its assertions constrain the payload shape — adapt without weakening); FULL suite (expect 353 = 345 + 8; report exact).

- [ ] **Step 5: Commit**
```powershell
git add -A
git commit -m "feat: persona roles - /role, built-in ops-analyst + ps-engineer, save/load persistence"
```

---

### Task 3: Project context (`POWERGENAI.md`)

**Files:**
- Create: `Private/Import-GenAIProjectContext.ps1`
- Modify: `Public/Start-GenAIChat.ps1`
- Test: `tests/Private.ProjectContext.Tests.ps1` (new)

- [ ] **Step 1: Failing tests:**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Import-GenAIProjectContext' {
    It 'returns null when neither file exists' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $r = Import-GenAIProjectContext -GlobalPath (Join-Path $TD 'none-g.md') -LocalPath (Join-Path $TD 'none-l.md')
            $null -eq $r.Context | Should -BeTrue
            @($r.Loaded).Count | Should -Be 0
        }
    }
    It 'loads global then local, blank-line joined' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $g = Join-Path $TD 'g.md'; $l = Join-Path $TD 'l.md'
            Set-Content -Path $g -Value 'GLOBAL RULES'
            Set-Content -Path $l -Value 'LOCAL RULES'
            $r = Import-GenAIProjectContext -GlobalPath $g -LocalPath $l
            $r.Context | Should -Be ("GLOBAL RULES`n`nLOCAL RULES")
            @($r.Loaded).Count | Should -Be 2
        }
    }
    It 'loads either alone' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $l = Join-Path $TD 'only-l.md'
            Set-Content -Path $l -Value 'LOCAL ONLY'
            $r = Import-GenAIProjectContext -GlobalPath (Join-Path $TD 'no.md') -LocalPath $l
            $r.Context | Should -Be 'LOCAL ONLY'
            @($r.Loaded) | Should -Be @($l)
        }
    }
    It 'caps at 16000 chars with the Truncated flag' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $g = Join-Path $TD 'big.md'
            Set-Content -Path $g -Value ('x' * 20000)
            $r = Import-GenAIProjectContext -GlobalPath $g -LocalPath (Join-Path $TD 'no.md')
            $r.Context.Length | Should -Be 16000
            $r.Truncated | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Verify red; Step 3a:** create `Private/Import-GenAIProjectContext.ps1`:

```powershell
function Import-GenAIProjectContext {
    <#
    .SYNOPSIS
        Loads standing project instructions from POWERGENAI.md files (global, then cwd).
    .DESCRIPTION
        The Claude-Code-style per-directory context: %APPDATA%\PowerGenAI\POWERGENAI.md
        (global) and .\POWERGENAI.md (project) concatenate (global first, blank-line joined)
        into the standing system prompt via Get-GenAISystemPrompt. Capped at 16000 chars.
        Returns @{ Context; Loaded (paths array); Truncated }.
    .PARAMETER GlobalPath
        Override for tests; defaults to %APPDATA%\PowerGenAI\POWERGENAI.md.
    .PARAMETER LocalPath
        Override for tests; defaults to .\POWERGENAI.md (resolved against the cwd).
    .EXAMPLE
        $pc = Import-GenAIProjectContext
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$GlobalPath = (Join-Path $env:APPDATA 'PowerGenAI\POWERGENAI.md'),
        [string]$LocalPath = (Join-Path (Get-Location).Path 'POWERGENAI.md')
    )

    $parts = [System.Collections.Generic.List[string]]::new()
    $loaded = [System.Collections.Generic.List[string]]::new()
    foreach ($p in @($GlobalPath, $LocalPath)) {
        if ($p -and (Test-Path $p)) {
            $text = (Get-Content -Path $p -Raw).Trim()
            if ($text.Length -gt 0) {
                $parts.Add($text)
                $loaded.Add($p)
            }
        }
    }
    if ($parts.Count -eq 0) { return @{ Context = $null; Loaded = @(); Truncated = $false } }

    $ctx = $parts -join "`n`n"
    $truncated = $false
    if ($ctx.Length -gt 16000) {
        $ctx = $ctx.Substring(0, 16000)
        $truncated = $true
    }
    return @{ Context = $ctx; Loaded = $loaded.ToArray(); Truncated = $truncated }
}
```

- [ ] **Step 3b: Start-GenAIChat** — immediately AFTER the provider-init block (the `if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_PROVIDER))` block added by the providers project), add:

```powershell
    # Standing project instructions (POWERGENAI.md): global %APPDATA% file + the cwd file.
    $projCtx = Import-GenAIProjectContext
    $script:genAIProjectContext = $projCtx.Context
    if (@($projCtx.Loaded).Count -gt 0) {
        $names = (@($projCtx.Loaded) -join ', ')
        $suffix = if ($projCtx.Truncated) { ' (truncated at 16k chars)' } else { '' }
        Write-Host ("* Project context: " + $names + $suffix) -ForegroundColor DarkGray
    }
```

- [ ] **Step 4: Verify** — ProjectContext 4/4; StartGenAIChat tests still green (they mock Write-Host and run headless — Import-GenAIProjectContext will find no POWERGENAI.md in the repo cwd... NOTE: the repo has CLAUDE.md but NOT POWERGENAI.md, so behavior is silent. If a stray POWERGENAI.md exists in the test cwd, tests could emit an extra Write-Host — harmless since tests don't pin call counts on Write-Host); FULL suite (expect 357 = 353 + 4; report exact).

- [ ] **Step 5: Commit**
```powershell
git add Private/Import-GenAIProjectContext.ps1 Public/Start-GenAIChat.ps1 tests/Private.ProjectContext.Tests.ps1
git commit -m "feat: POWERGENAI.md project context (global + per-directory) in the standing prompt"
```

---

### Task 4: `/attach`

**Files:**
- Create: `Public/Add-GenAIAttachment.ps1`
- Test: `tests/Public.AddGenAIAttachment.Tests.ps1` (new)

- [ ] **Step 1: Failing tests:**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Add-GenAIAttachment (/attach)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIPendingAttachment = $null } }
    AfterEach { InModuleScope PowerGenAI { $script:genAIPendingAttachment = $null } }
    It 'is registered as /attach' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('attach') | Should -BeTrue }
    }
    It 'stages a file for the next turn' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $f = Join-Path $TD 'log.txt'
            Set-Content -Path $f -Value "line one`nline two"
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput $f
            $script:genAIPendingAttachment.Path | Should -Be $f
            $script:genAIPendingAttachment.Content | Should -Match 'line two'
        }
    }
    It 'refuses files over 200KB' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $f = Join-Path $TD 'big.bin'
            Set-Content -Path $f -Value ('x' * 250000) -NoNewline
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput $f
            $null -eq $script:genAIPendingAttachment | Should -BeTrue
            Should -Invoke Write-Host -ParameterFilter { $Object -match '200KB' }
        }
    }
    It 'reports a missing file without staging' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput 'C:\nope\missing.txt'
            $null -eq $script:genAIPendingAttachment | Should -BeTrue
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'not found' }
        }
    }
    It 'bare shows pending; clear drops it' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $f = Join-Path $TD 'a.txt'; Set-Content -Path $f -Value 'x'
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput $f
            Add-GenAIAttachment -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'a\.txt' }
            Add-GenAIAttachment -CommandInput 'clear'
            $null -eq $script:genAIPendingAttachment | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Verify red; Step 3:** create `Public/Add-GenAIAttachment.ps1`:

```powershell
function Add-GenAIAttachment {
    <#
    .SYNOPSIS
        Stages a local file to ride along with your NEXT message (the /attach command).
    .DESCRIPTION
        One-shot: the next successful chat turn sends the file content (fenced, with its
        path) ahead of your typed message, then the staging clears. A failed turn keeps the
        attachment so a retry still carries it. Bare /attach shows what is staged;
        /attach clear drops it. Files over 200KB are refused (trim or split them first).
    .PARAMETER CommandInput
        A file path to stage, 'clear', or empty to show the pending attachment.
    .EXAMPLE
        /attach C:\logs\app.log
    .NOTES
        PowerShell 7.6+. Registered as /attach. Local read only - nothing is sent until your
        next message.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($arg)) {
        if ($script:genAIPendingAttachment) {
            $a = $script:genAIPendingAttachment
            Write-Host "`n* Pending attachment: $($a.Path) ($($a.Content.Length) chars). Sent with your next message; /attach clear to drop.`n" -ForegroundColor Yellow
        } else {
            Write-Host "`n* No pending attachment. /attach <path> stages one.`n" -ForegroundColor Gray
        }
        return
    }
    if ($arg -eq 'clear') {
        $script:genAIPendingAttachment = $null
        Write-Host "`n* Attachment cleared.`n" -ForegroundColor Green
        return
    }
    if (-not (Test-Path $arg -PathType Leaf)) {
        Write-Host "`n* File not found: $arg`n" -ForegroundColor Red
        return
    }
    $size = (Get-Item $arg).Length
    if ($size -gt 200KB) {
        Write-Host "`n* $arg is $([Math]::Round($size/1KB))KB - the /attach cap is 200KB. Trim or /summarize-log it instead.`n" -ForegroundColor Red
        return
    }
    $content = Get-Content -Path $arg -Raw
    $script:genAIPendingAttachment = @{ Path = (Resolve-Path $arg).Path; Content = $content }
    $lines = ($content -split "`n").Count
    Write-Host "`n* Staged $arg ($lines lines, $($content.Length) chars). It rides with your next message.`n" -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'attach' -Description 'Stage a file to send with your next message (/attach <path>)' -Type 'Action' -Action {
    param($CommandInput)
    Add-GenAIAttachment -CommandInput $CommandInput
}
```

- [ ] **Step 4: Verify (5/5); Step 5: Commit**
```powershell
git add Public/Add-GenAIAttachment.ps1 tests/Public.AddGenAIAttachment.Tests.ps1
git commit -m "feat: /attach - one-shot file attachment for the next message"
```

---

### Task 5: `/history` + `/export`

**Files:**
- Create: `Private/ConvertTo-GenAIMarkdownTranscript.ps1`, `Public/Search-GenAIConversation.ps1`, `Public/Export-GenAIConversation.ps1`
- Test: `tests/Public.HistoryExport.Tests.ps1` (new)

- [ ] **Step 1: Failing tests:**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAIMarkdownTranscript' {
    It 'renders frontmatter and role sections in order' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = 'first question' },
                @{ role = 'assistant'; content = 'first answer' },
                @{ role = 'system'; content = 'context note' }
            )
            $md = ConvertTo-GenAIMarkdownTranscript -Messages $msgs -Model 'm1' -Provider 'stark'
            $md | Should -Match '(?s)^---.*model: m1.*provider: stark.*turns: 3.*---'
            $md | Should -Match '(?s)## User.*first question.*## Assistant.*first answer.*## System.*context note'
        }
    }
    It 'handles an empty history' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAIMarkdownTranscript -Messages @() -Model 'm' -Provider 'p') | Should -Match 'turns: 0'
        }
    }
}

Describe 'Export-GenAIConversation (/export)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIChatHistory = @() } }
    It 'is registered as /export' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('export') | Should -BeTrue }
    }
    It 'refuses an empty history' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Export-GenAIConversation -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Nothing to export' }
        }
    }
    It 'writes markdown to an explicit path' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'q' }, @{ role = 'assistant'; content = 'a' })
            $script:genAIActiveModel = 'm1'
            Mock Write-Host { }
            $out = Join-Path $TD 'x.md'
            Export-GenAIConversation -CommandInput $out
            (Get-Content -Path $out -Raw) | Should -Match '## User'
        }
    }
    It 'clip copies to the clipboard' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'q' }, @{ role = 'assistant'; content = 'a' })
            Mock Set-Clipboard { }
            Mock Write-Host { }
            Export-GenAIConversation -CommandInput 'clip'
            Should -Invoke Set-Clipboard -Times 1 -Exactly
        }
    }
}

Describe 'Search-GenAIConversation (/history)' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:histDir = Join-Path $TD 'conv'
            New-Item -ItemType Directory -Path $script:histDir -Force | Out-Null
            @{ messages = @(@{ role = 'user'; content = 'firewall rule for rdp' }, @{ role = 'assistant'; content = 'use 3389' }) } |
                ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $script:histDir 'net-chat.json')
            @{ messages = @(@{ role = 'user'; content = 'pester mocking' }, @{ role = 'assistant'; content = 'InModuleScope' }) } |
                ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $script:histDir 'test-chat.json')
        }
    }
    It 'is registered as /history' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('history') | Should -BeTrue }
    }
    It 'bare lists all saves with snippets' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIConversationPath { $script:histDir }
            Mock Write-Host { }
            Search-GenAIConversation -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'net-chat' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'test-chat' }
        }
    }
    It 'a query filters to content matches with counts' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIConversationPath { $script:histDir }
            Mock Write-Host { }
            Search-GenAIConversation -CommandInput 'firewall'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'net-chat' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -match 'test-chat' }
        }
    }
}
```

- [ ] **Step 2: Verify red; Step 3a:** create `Private/ConvertTo-GenAIMarkdownTranscript.ps1`:

```powershell
function ConvertTo-GenAIMarkdownTranscript {
    <#
    .SYNOPSIS
        Formats a conversation as a human-readable Markdown transcript. Pure.
    .DESCRIPTION
        YAML frontmatter (exported/provider/model/turns) then '## User' / '## Assistant' /
        '## System' sections in message order. For documentation, tickets, and evidence -
        /save remains the machine-resumable format.
    .PARAMETER Messages
        The history array (@{ role; content }).
    .PARAMETER Model
        Model id for the frontmatter.
    .PARAMETER Provider
        Provider name for the frontmatter.
    .PARAMETER Exported
        Timestamp string; defaults to now (parameterized so tests can pin it).
    .EXAMPLE
        ConvertTo-GenAIMarkdownTranscript -Messages $script:genAIChatHistory -Model 'm' -Provider 'stark'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure given its inputs.
    #>
    [CmdletBinding()]
    param(
        $Messages = @(),
        [string]$Model = '',
        [string]$Provider = '',
        [string]$Exported = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    )

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('---')
    [void]$sb.AppendLine("exported: $Exported")
    [void]$sb.AppendLine("provider: $Provider")
    [void]$sb.AppendLine("model: $Model")
    [void]$sb.AppendLine("turns: $(@($Messages).Count)")
    [void]$sb.AppendLine('---')
    foreach ($m in @($Messages)) {
        $heading = switch ([string]$m.role) {
            'user' { '## User' }
            'assistant' { '## Assistant' }
            default { '## System' }
        }
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine($heading)
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine([string]$m.content)
    }
    return $sb.ToString()
}
```

- [ ] **Step 3b:** create `Public/Export-GenAIConversation.ps1`:

```powershell
function Export-GenAIConversation {
    <#
    .SYNOPSIS
        Exports the current conversation as readable Markdown (the /export command).
    .DESCRIPTION
        Bare: writes %APPDATA%\PowerGenAI\exports\chat-<timestamp>.md and prints the path.
        With a path: writes there. 'clip': copies the Markdown to the clipboard. /save stays
        the resumable JSON format; /export is for documentation and evidence.
    .PARAMETER CommandInput
        Output path, 'clip', or empty for the default exports folder.
    .EXAMPLE
        /export C:\reports\triage-session.md
    .NOTES
        PowerShell 7.6+. Registered as /export.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    if (@($script:genAIChatHistory).Count -eq 0) {
        Write-Host "`n* Nothing to export yet.`n" -ForegroundColor Yellow
        return
    }
    $provider = if ($script:genAIProvider) { $script:genAIProvider.Name } else { 'stark' }
    $md = ConvertTo-GenAIMarkdownTranscript -Messages $script:genAIChatHistory -Model ([string]$script:genAIActiveModel) -Provider $provider

    $arg = ([string]$CommandInput).Trim().Trim('"')
    if ($arg -eq 'clip') {
        try {
            Set-Clipboard -Value $md
            Write-Host "`n* Transcript copied to the clipboard.`n" -ForegroundColor Green
        } catch {
            Write-Host "`n* Clipboard unavailable: $_`n" -ForegroundColor Red
        }
        return
    }
    $path = $arg
    if ([string]::IsNullOrWhiteSpace($path)) {
        $dir = Join-Path $env:APPDATA 'PowerGenAI\exports'
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $path = Join-Path $dir ("chat-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.md')
    }
    try {
        Set-Content -Path $path -Value $md -Encoding utf8
        Write-Host "`n* Exported $(@($script:genAIChatHistory).Count) turns to $path`n" -ForegroundColor Green
    } catch {
        Write-Host "`n* Export failed: $_`n" -ForegroundColor Red
    }
}

Register-GenAISlashCommand -Name 'export' -Description 'Export the conversation as Markdown (/export [path|clip])' -Type 'Action' -Action {
    param($CommandInput)
    Export-GenAIConversation -CommandInput $CommandInput
}
```

- [ ] **Step 3c:** create `Public/Search-GenAIConversation.ps1`:

```powershell
function Search-GenAIConversation {
    <#
    .SYNOPSIS
        Lists and searches saved conversations (the /history command).
    .DESCRIPTION
        Bare: the newest saves with date, turn count, and a first-message snippet. With a
        query: case-insensitive substring search across ALL message content, showing matching
        saves with match counts and the first matching line. Scans at most the 100 newest
        files. Load one with /load <name>.
    .PARAMETER CommandInput
        Search text; empty lists.
    .EXAMPLE
        /history firewall
    .NOTES
        PowerShell 7.6+. Registered as /history. Local only - no gateway call.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $dir = Get-GenAIConversationPath
    if (-not (Test-Path $dir)) {
        Write-Host "`n* No saved conversations yet. /save <name> creates one.`n" -ForegroundColor Gray
        return
    }
    $files = @(Get-ChildItem -Path $dir -Filter '*.json' -File | Sort-Object LastWriteTime -Descending)
    if ($files.Count -eq 0) {
        Write-Host "`n* No saved conversations yet. /save <name> creates one.`n" -ForegroundColor Gray
        return
    }
    $overflow = $files.Count -gt 100
    $files = @($files | Select-Object -First 100)
    $query = ([string]$CommandInput).Trim()

    Write-Host "`nSaved conversations$(if ($query) { " matching '$query'" }):" -ForegroundColor Yellow
    $shown = 0
    foreach ($f in $files) {
        try { $payload = Get-Content -Path $f.FullName -Raw | ConvertFrom-Json } catch { continue }
        $msgs = if ($payload.PSObject.Properties['messages']) { @($payload.messages) } else { @($payload) }
        $firstUser = ($msgs | Where-Object { $_.role -eq 'user' } | Select-Object -First 1).content
        $snippet = if ($firstUser) { ($firstUser -replace '\s+', ' ').Substring(0, [Math]::Min(60, $firstUser.Length)) } else { '' }

        if ($query) {
            $hits = @($msgs | Where-Object { $_.content -and ($_.content -match [regex]::Escape($query)) })
            if ($hits.Count -eq 0) { continue }
            $firstHitLine = (($hits[0].content -split "`n") | Where-Object { $_ -match [regex]::Escape($query) } | Select-Object -First 1)
            if ($firstHitLine.Length -gt 70) { $firstHitLine = $firstHitLine.Substring(0, 70) }
            Write-Host ("  " + $f.BaseName.PadRight(24) + $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') + "  $($hits.Count) match(es)") -ForegroundColor Gray
            Write-Host ("      ...$($firstHitLine.Trim())") -ForegroundColor DarkGray
        } else {
            Write-Host ("  " + $f.BaseName.PadRight(24) + $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') + "  $(@($msgs).Count) turns  $snippet") -ForegroundColor Gray
        }
        $shown++
    }
    if ($shown -eq 0) { Write-Host '  (no matches)' -ForegroundColor Gray }
    if ($overflow) { Write-Host '  (only the 100 newest saves were scanned)' -ForegroundColor DarkGray }
    Write-Host "`n  Load one with /load <name>`n" -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name 'history' -Description 'List or search saved conversations (/history [text])' -Type 'Action' -Action {
    param($CommandInput)
    Search-GenAIConversation -CommandInput $CommandInput
}
```

NOTE: `$msgs = if ($payload.PSObject.Properties['messages'])...` handles BOTH the Task 2 wrapper shape and legacy bare arrays — keep it even if Task 2 changed the save shape.

- [ ] **Step 4: Verify (9/9); FULL suite (expect 371 = 357 + 5 (T4) + 9 (T5); report exact).**

- [ ] **Step 5: Commit**
```powershell
git add Private/ConvertTo-GenAIMarkdownTranscript.ps1 Public/Search-GenAIConversation.ps1 Public/Export-GenAIConversation.ps1 tests/Public.HistoryExport.Tests.ps1
git commit -m "feat: /history search + /export markdown transcript"
```

---

### Task 6: Docs + full CI

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: CLAUDE.md.**
1a. Deploy boundary line: it currently lists `PowerGenAI.psd1`, `PowerGenAI.psm1`, `Public\`, `Private\`, `Skills\` — add `Roles\` after `Skills\` (with a parenthetical `(built-in persona roles)`).
1b. Architecture: after the Providers bullet, add:
```
- Personas & context: `/role` (Roles\*.md built-ins ops-analyst/ps-engineer + %APPDATA% user
  roles; body = system prompt) and `POWERGENAI.md` (global %APPDATA% + per-directory) compose
  into a STANDING system prompt prepended to outbound turns (`Get-GenAISystemPrompt`) - never
  trimmed, never in history; /context still appends history system turns. QoL: `/attach`
  (one-shot file with the next message, 200KB cap, kept on failed turns), `/history [text]`
  (search saved conversations), `/export [path|clip]` (Markdown transcript).
```
1c. In the QoL sentence of the Architecture intro bullet for Public/ (the one listing /save //load //retry //tokens), append `/role`, `/attach`, `/history`, `/export` naturally if a list exists; otherwise skip (the new bullet covers it) and report.

- [ ] **Step 2:** `./build.ps1 -Task CI` — lint at the 5-finding/0-error baseline (the new Public Set-* functions: `Set-GenAIRole` will trip PSUseShouldProcess — it should already carry the established suppression from its creation task; if any NEW finding appears, suppress per pattern with truthful justification and report). ALL tests pass (expect 371; report exact).

- [ ] **Step 3: Commit**
```powershell
git add -A
git commit -m "docs: roles/context/attach/history/export - architecture + deploy boundary"
```

---

## Plan self-review (done at write time)

- **Spec coverage:** §1 -> T1; §2 -> T2; §3 -> T5 (Search); §4 -> T3; §5 -> T4; §6 -> T5 (Export+transcript). ACs: 1 -> T6; 2 -> T1 tests; 3 -> T2 tests; 4 -> T1+T4 tests; 5 -> T3 tests; 6 -> T5 tests; 7 -> T6 (deploy boundary) + no buildfeature/gateway diffs anywhere in this plan.
- **Placeholders:** none. READ-FIRST adapt points: T2-3d (save/load payload shape) and T6-1c (QoL list) — both instruct read+report.
- **Gotcha pre-empted:** Set-GenAIRole DOES NOT carry a suppression in its T2 code — ADD `[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets an in-memory session persona; no system state is changed.')]` above its [CmdletBinding()] when creating it in T2 (correcting this plan's own T2 listing - report as a plan-noted addition).
- **Type consistency:** $script:genAIActiveRole = @{Name;System} across T1 core, T2 command, T2 persistence; $script:genAIPendingAttachment = @{Path;Content} across T1 consumption and T4 staging; transcript params match the /export call; /history tolerates both save shapes.
- **Suite arithmetic:** 337 + 8 (T1) + 8 (T2) + 4 (T3) + 5 (T4) + 9 (T5) = 371.
```

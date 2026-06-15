# /compact Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per `docs/superpowers/specs/2026-06-14-compact-command-design.md`: `/compact [focus]` summarizes old conversation turns (fast model, provider-agnostic) and keeps the recent ones verbatim.

**Architecture:** T1 two pure helpers (build the summarizer request; transform history). T2 the `/compact` command orchestrating them with a TUI-gated spinner. T3 docs + CI.

**Tech Stack:** PowerShell 7.6, Pester 5. The summarize call is mocked in tests; the spinner is thin glue.

**Conventions binding every task:**
- Interactive shell is 5.1; module imports ONLY under pwsh. Pester via: `pwsh -NoProfile -Command "Set-Location 'C:\Users\jason\code\power-genai'; Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. `./build.ps1` self-re-execs.
- New files ASCII unless they need bullets (then BOM). Existing files carry BOMs - edit text only. CBH with `.NOTES PowerShell 7.6+.` Match the Register-GenAISlashCommand idiom of an existing Public file (read Set-GenAIModel.ps1 first).
- If an anchor mismatches, STOP and report BLOCKED quoting what you found.
- Commit per task with the message given.

---

### Task 1: Pure helpers - `Get-GenAICompaction.ps1`

**Files:**
- Create: `Private/Get-GenAICompaction.ps1` (two functions)
- Test: `tests/Private.Compaction.Tests.ps1` (new)

- [ ] **Step 1: Write the failing tests**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAICompactionMessages' {
    It 'builds a system compress instruction + a user transcript' {
        InModuleScope PowerGenAI {
            $hist = @(
                @{ role = 'user'; content = 'how do I list services' },
                @{ role = 'assistant'; content = 'Get-Service' }
            )
            $m = @(Get-GenAICompactionMessages -History $hist)
            $m[0].role | Should -Be 'system'
            $m[0].content | Should -Match 'summary'
            $m[1].role | Should -Be 'user'
            $m[1].content | Should -Match 'list services'
            $m[1].content | Should -Match 'Get-Service'
        }
    }
    It 'appends a focus hint when given' {
        InModuleScope PowerGenAI {
            $m = @(Get-GenAICompactionMessages -History @(@{ role='user'; content='x' }) -Focus 'the firewall decisions')
            $m[0].content | Should -Match 'firewall decisions'
        }
    }
    It 'omits the focus line when not given' {
        InModuleScope PowerGenAI {
            $m = @(Get-GenAICompactionMessages -History @(@{ role='user'; content='x' }))
            $m[0].content | Should -Not -Match 'Focus on'
        }
    }
}

Describe 'Get-GenAICompactedHistory' {
    It 'prepends the summary and keeps the last KeepRecent original messages' {
        InModuleScope PowerGenAI {
            $hist = @(
                @{ role='user'; content='m1' }, @{ role='assistant'; content='m2' },
                @{ role='user'; content='m3' }, @{ role='assistant'; content='m4' },
                @{ role='user'; content='m5' }, @{ role='assistant'; content='m6' }
            )
            $new = @(Get-GenAICompactedHistory -History $hist -Summary 'SUM' -KeepRecent 4)
            $new.Count | Should -Be 5
            $new[0].role | Should -Be 'system'
            $new[0].content | Should -Match 'SUM'
            $new[0].content | Should -Match 'Earlier conversation summary'
            $new[1].content | Should -Be 'm3'
            $new[4].content | Should -Be 'm6'
        }
    }
    It 'keeps all originals when history is shorter than KeepRecent' {
        InModuleScope PowerGenAI {
            $hist = @(@{ role='user'; content='only' })
            $new = @(Get-GenAICompactedHistory -History $hist -Summary 'S' -KeepRecent 4)
            $new.Count | Should -Be 2
            $new[1].content | Should -Be 'only'
        }
    }
}
```

- [ ] **Step 2: Run to verify failure.**

- [ ] **Step 3: Implement** - create `Private/Get-GenAICompaction.ps1`:

```powershell
function Get-GenAICompactionMessages {
    <#
    .SYNOPSIS
        Builds the summarizer request that condenses a stretch of conversation history.
    .DESCRIPTION
        Pure. Returns an OpenAI-style messages array: a system instruction to compress the
        conversation faithfully (key decisions, facts, names, open questions; concise) plus a
        single user message holding the role-tagged transcript to summarize. An optional focus
        hint biases the summary toward a topic.
    .PARAMETER History
        The conversation turns to summarize (@{ role; content }).
    .PARAMETER Focus
        Optional topic to emphasize.
    .EXAMPLE
        Get-GenAICompactionMessages -History $old -Focus 'the firewall config'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $History = @(),
        [string]$Focus = ''
    )

    $instruction = "You compress conversations into a faithful summary. Preserve key decisions, facts, names, identifiers, and unresolved questions. Be concise (aim for under 600 tokens). Output ONLY the summary, no preamble."
    if (-not [string]::IsNullOrWhiteSpace($Focus)) {
        $instruction += " Focus on: " + $Focus.Trim() + "."
    }

    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($m in @($History)) { $parts.Add(("[" + $m.role + "] " + [string]$m.content)) }
    $transcript = $parts -join "`n"

    return @(
        @{ role = 'system'; content = $instruction },
        @{ role = 'user'; content = ("Summarize this conversation:`n`n" + $transcript) }
    )
}

function Get-GenAICompactedHistory {
    <#
    .SYNOPSIS
        Replaces history with a summary message plus the most recent turns verbatim.
    .DESCRIPTION
        Pure. Returns a new history array: a single system-role message carrying the summary,
        followed by the last KeepRecent entries of the ORIGINAL history unchanged. Shorter
        histories keep whatever they have.
    .PARAMETER History
        The full original history (@{ role; content }).
    .PARAMETER Summary
        The summary text for the prepended system message.
    .PARAMETER KeepRecent
        How many trailing raw messages to keep verbatim (default 4 = ~2 exchanges).
    .EXAMPLE
        $script:genAIChatHistory = Get-GenAICompactedHistory -History $script:genAIChatHistory -Summary $s -KeepRecent 4
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $History = @(),
        [string]$Summary = '',
        [int]$KeepRecent = 4
    )

    $all = @($History)
    $tail = if ($all.Count -le $KeepRecent) { $all } else { $all[($all.Count - $KeepRecent)..($all.Count - 1)] }
    $summaryMsg = @{ role = 'system'; content = ("[Earlier conversation summary]`n" + $Summary) }
    return @($summaryMsg) + @($tail)
}
```

- [ ] **Step 4: Run to verify pass (5/5).**

- [ ] **Step 5: Commit**
```powershell
git add Private/Get-GenAICompaction.ps1 tests/Private.Compaction.Tests.ps1
git commit -m "feat: pure compaction helpers (summarizer request + keep/replace transform)"
```

---

### Task 2: The `/compact` command - `Set-GenAICompaction.ps1`

**Files:**
- Create: `Public/Set-GenAICompaction.ps1`
- Test: `tests/Public.SetGenAICompaction.Tests.ps1` (new)

- [ ] **Step 1: Write the failing tests**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAICompaction (/compact)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            $script:genAIClaudeSessionId = 'leftover'
            $script:genAITuiActive = $false
            $script:genAIActiveModel = 'm'
        }
    }
    It 'is registered as /compact' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('compact') | Should -BeTrue }
    }
    It 'does nothing for a short history' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(@{ role='user'; content='a' }, @{ role='assistant'; content='b' })
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { 'SUMMARY' }
            Set-GenAICompaction -CommandInput ''
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
            $script:genAIChatHistory.Count | Should -Be 2
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Nothing to compact' }
        }
    }
    It 'summarizes the old turns, keeps recent ones, and resets the claude session' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role='user'; content='q1' }, @{ role='assistant'; content='a1' },
                @{ role='user'; content='q2' }, @{ role='assistant'; content='a2' },
                @{ role='user'; content='q3' }, @{ role='assistant'; content='a3' },
                @{ role='user'; content='q4' }, @{ role='assistant'; content='a4' }
            )
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { 'COMPACT SUMMARY' }
            Set-GenAICompaction -CommandInput ''
            Should -Invoke Invoke-GenAIBuildCall -Times 1 -Exactly
            $script:genAIChatHistory.Count | Should -Be 5      # summary + last 4
            $script:genAIChatHistory[0].role | Should -Be 'system'
            $script:genAIChatHistory[0].content | Should -Match 'COMPACT SUMMARY'
            $script:genAIChatHistory[1].content | Should -Be 'q3'
            $null -eq $script:genAIClaudeSessionId | Should -BeTrue
        }
    }
    It 'passes the focus hint through to the summarizer' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role='user'; content='q1' }, @{ role='assistant'; content='a1' },
                @{ role='user'; content='q2' }, @{ role='assistant'; content='a2' },
                @{ role='user'; content='q3' }, @{ role='assistant'; content='a3' }
            )
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall {
                if (($Messages[0].content -notmatch 'firewall')) { throw 'NO FOCUS' }
                'S'
            }
            Set-GenAICompaction -CommandInput 'firewall'
            Should -Invoke Invoke-GenAIBuildCall -Times 1 -Exactly
        }
    }
    It 'leaves history intact when the summarize call fails' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role='user'; content='q1' }, @{ role='assistant'; content='a1' },
                @{ role='user'; content='q2' }, @{ role='assistant'; content='a2' },
                @{ role='user'; content='q3' }, @{ role='assistant'; content='a3' }
            )
            $before = $script:genAIChatHistory.Count
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { throw 'gateway down' }
            Set-GenAICompaction -CommandInput ''
            $script:genAIChatHistory.Count | Should -Be $before
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Compaction failed' }
        }
    }
}
```

- [ ] **Step 2: Verify red.**

- [ ] **Step 3: Implement** - create `Public/Set-GenAICompaction.ps1` (read Public/Set-GenAIModel.ps1 first and match its Register-GenAISlashCommand idiom):

```powershell
function Set-GenAICompaction {
    <#
    .SYNOPSIS
        Compacts the conversation: summarizes older turns, keeps the recent ones (the /compact command).
    .DESCRIPTION
        Summarizes everything but the last few exchanges into a single stored summary so a long
        session can continue without losing early context (unlike the silent oldest-drop the
        token trimmer does). Provider-agnostic - the summary is produced by the fast model
        through the active provider. An optional focus hint biases the summary. The claude
        provider's server-side session is reset so its next turn re-sends the compacted history.
    .PARAMETER CommandInput
        Optional focus hint (e.g. /compact the firewall decisions).
    .EXAMPLE
        /compact
    .EXAMPLE
        /compact the RDP login investigation
    .NOTES
        PowerShell 7.6+. Registered as /compact. Local history only - one fast-model summarize call.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $keepRecent = 4
    $hist = @($script:genAIChatHistory)
    if ($hist.Count -le ($keepRecent + 1)) {
        Write-Host "`n• Nothing to compact yet (need more than a few turns).`n" -ForegroundColor Yellow
        return
    }

    $toSummarize = $hist[0..($hist.Count - $keepRecent - 1)]
    $focus = ([string]$CommandInput).Trim()
    $messages = Get-GenAICompactionMessages -History $toSummarize -Focus $focus

    $spinner = $null
    if ($script:genAITuiActive -and $script:genAITuiState) {
        $spinner = Start-GenAISpinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3
    }
    $summary = $null
    try {
        $summary = Invoke-GenAIBuildCall -Messages $messages -Model (Get-GenAIFastModel) -Temperature 0.2 -MaxTokens 800
    } catch {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3; $spinner = $null }
        Write-Host ("`n• Compaction failed: " + $_.Exception.Message + ". History unchanged.`n") -ForegroundColor Red
        return
    } finally {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3; $spinner = $null }
    }

    if ([string]::IsNullOrWhiteSpace([string]$summary)) {
        Write-Host "`n• Compaction produced no summary; history unchanged.`n" -ForegroundColor Red
        return
    }

    $before = $hist.Count
    $script:genAIChatHistory = Get-GenAICompactedHistory -History $hist -Summary ([string]$summary) -KeepRecent $keepRecent
    $script:genAIClaudeSessionId = $null
    $after = @($script:genAIChatHistory).Count
    Write-Host ("`n• Compacted: " + ($before - $keepRecent) + " older turns summarized; kept the last " + $keepRecent + " ($before -> $after messages).`n") -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'compact' -Description 'Summarize older turns, keep the recent ones (/compact [focus])' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAICompaction -CommandInput $CommandInput
}
```

(If Set-GenAIModel's registration idiom differs from this scriptblock shape, adapt to match it and report.)

- [ ] **Step 4: Verify** - new file 6/6; full suite via `./build.ps1 -Task Test` (expect 401 = 390 + 5 (T1) + 6 (T2); report exact).

- [ ] **Step 5: Commit**
```powershell
git add Public/Set-GenAICompaction.ps1 tests/Public.SetGenAICompaction.Tests.ps1
git commit -m "feat: /compact command - fast-model summarize, keep recent, reset claude session"
```

---

### Task 3: Docs + full CI

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: CLAUDE.md** - in the Architecture QoL list that mentions `/attach`, `/history`, `/export`, add `/compact` (semantic context compaction): find the sentence listing those and append `, /compact (summarize older turns, keeping recent ones)`. If the exact list differs, add a natural mention near the personas/QoL bullet and report.

- [ ] **Step 2: Full CI** - `./build.ps1 -Task CI`: lint at the 5-finding/0-error baseline (Set-GenAICompaction uses the `Set-` verb -> may trip PSUseShouldProcess; if so, add the established `[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Rewrites the in-memory conversation history; no system state is changed.')]` above its [CmdletBinding()] and report). ALL tests pass (report exact, ~401).

- [ ] **Step 3: Commit**
```powershell
git add -A
git commit -m "docs: /compact in the architecture notes"
```

---

## Plan self-review (done at write time)

- **Spec coverage:** §1 helpers -> T1; §2 command -> T2; §3 components covered. ACs: 1 -> T3; 2 -> T1 tests; 3 -> T2 tests (guard, replace, claude-reset, failure-keeps-history); 4 -> T2 (Invoke-GenAIBuildCall path); 5 -> T3.
- **Placeholders:** none; the registrar-idiom and CLAUDE.md-list adapt points instruct read+report.
- **Type consistency:** Get-GenAICompactionMessages output (system+user messages) feeds Invoke-GenAIBuildCall -Messages (matches its OpenAI-array contract); Get-GenAICompactedHistory output (@{role;content}) matches $script:genAIChatHistory; KeepRecent=4 consistent across the command guard (count <= 5), the slice, and the helper default; the spinner Row/Col (Height-1, 3) matches the buildfeature generation spinner.
- **Suite arithmetic:** 390 + 5 (T1) + 6 (T2) = 401.
- **Self-noted addition:** Set-GenAICompaction will need the ShouldProcess suppression (the Set- verb) - flagged in T3 Step 2 so it lands at the file's creation or in the CI task.
```

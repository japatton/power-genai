# buildfeature Streams In-TUI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per `docs/superpowers/specs/2026-06-13-buildfeature-stream-design.md`: a dual-mode output sink lets `/buildfeature` stream its progress live inside the TUI (status, preview, spinner, inline prompts) instead of flashing to the classic-screen modal.

**Architecture:** T1 the `Write-GenAIOutput` sink (Write-Host in classic/tests, append+render in the TUI). T2 convert New-GenAIFeature's executing Write-Host calls to the sink. T3 a TUI-gated spinner over the silent generation call. T4 dispatch the command uncaptured so the sink renders live. T5 docs + CI.

**Tech Stack:** PowerShell 7.6, Pester 5. The sink's render branch and the spinner are the existing thin/untested TUI layers; their pieces (Add-GenAITuiLine, the spinner frames) are already tested.

**Conventions binding every task:**
- Interactive shell is 5.1; module imports ONLY under pwsh. Pester via: `pwsh -NoProfile -Command "Set-Location 'C:\Users\jason\code\power-genai'; Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. `./build.ps1` self-re-execs.
- New files ASCII; existing files carry BOMs - edit text only. CBH with `.NOTES PowerShell 7.6+.`
- If an anchor mismatches, STOP and report BLOCKED quoting what you found.
- Commit per task with the message given.

---

### Task 1: `Write-GenAIOutput` - the dual-mode sink

**Files:**
- Create: `Private/Write-GenAIOutput.ps1`
- Test: `tests/Private.WriteGenAIOutput.Tests.ps1` (new)

- [ ] **Step 1: Write the failing tests**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Write-GenAIOutput' {
    Context 'classic / non-TUI (the test default)' {
        BeforeEach { InModuleScope PowerGenAI { $script:genAITuiActive = $false; $script:genAITuiState = $null } }
        It 'writes a single line via Write-Host with the given color' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text 'hello' -Color 'Cyan'
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'hello' -and $ForegroundColor -eq 'Cyan' }
            }
        }
        It 'defaults the color to Gray' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text 'x'
                Should -Invoke Write-Host -ParameterFilter { $ForegroundColor -eq 'Gray' }
            }
        }
        It 'splits a multi-line string into one Write-Host per line' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text "a`nb`nc" -Color 'Gray'
                Should -Invoke Write-Host -Times 3 -Exactly
            }
        }
        It 'still emits a blank line for empty text' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text ''
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '' }
            }
        }
    }
    Context 'TUI active' {
        It 'appends each line to the live state and renders once' {
            InModuleScope PowerGenAI {
                $script:genAITuiActive = $true
                $script:genAITuiState = @{
                    Lines = [System.Collections.Generic.List[hashtable]]::new()
                    ScrollOffset = 0; NewWhileScrolled = 0; Width = 40; Height = 10
                    Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                }
                $script:genAITuiPrevRows = @()
                Mock Get-GenAITuiFrame { @{ Rows = @('r'); CursorCol = 1 } }
                Mock Invoke-GenAITuiRender { @('r') }
                try {
                    Write-GenAIOutput -Text "line one`nline two" -Color 'Green'
                    $script:genAITuiState.Lines.Count | Should -Be 2
                    $script:genAITuiState.Lines[0].Text | Should -Be 'line one'
                    $script:genAITuiState.Lines[1].Color | Should -Be 'Green'
                    Should -Invoke Invoke-GenAITuiRender -Times 1 -Exactly
                } finally { $script:genAITuiActive = $false; $script:genAITuiState = $null }
            }
        }
    }
}
```

- [ ] **Step 2: Run to verify failure** (function missing).

- [ ] **Step 3: Implement** - create `Private/Write-GenAIOutput.ps1`:

```powershell
function Write-GenAIOutput {
    <#
    .SYNOPSIS
        Emits a line of command output to whichever surface is live: the TUI buffer or the console.
    .DESCRIPTION
        The dual-mode output primitive for interactive commands that must render progressively
        AND run uncaptured under the TUI alt-screen (e.g. /buildfeature). When the TUI is active
        (and its state is published) each newline-split line is appended via Add-GenAITuiLine and
        the frame is re-rendered once. Otherwise - classic mode, non-TUI hosts, and tests - it is
        plain Write-Host, so existing behavior and test mocks are unchanged.
    .PARAMETER Text
        The text to emit (may contain newlines; split into lines).
    .PARAMETER Color
        ConsoleColor name (default Gray).
    .EXAMPLE
        Write-GenAIOutput -Text "`n• Saved." -Color 'Green'
    .NOTES
        PowerShell 7.6+. Private (not exported). The TUI render branch is the thin/untested layer;
        the classic branch and the per-line append are covered.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Text = '',
        [string]$Color = 'Gray'
    )

    $lines = ($Text -replace "`r`n", "`n") -split "`n"
    if ($script:genAITuiActive -and $script:genAITuiState) {
        foreach ($ln in $lines) { Add-GenAITuiLine -State $script:genAITuiState -Text $ln -Color $Color }
        $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State $script:genAITuiState)
    } else {
        foreach ($ln in $lines) { Write-Host -Object $ln -ForegroundColor $Color }
    }
}
```

- [ ] **Step 4: Run to verify pass (5/5).**

- [ ] **Step 5: Commit**
```powershell
git add Private/Write-GenAIOutput.ps1 tests/Private.WriteGenAIOutput.Tests.ps1
git commit -m "feat: Write-GenAIOutput dual-mode sink (TUI buffer or console)"
```

---

### Task 2: Convert New-GenAIFeature's executing output to the sink

**Files:**
- Modify: `Public/New-GenAIFeature.ps1`

This is a mechanical, complete conversion of every EXECUTING `Write-Host` to `Write-GenAIOutput`. The transformation is deterministic:
- `Write-Host <textExpr> -ForegroundColor <colorExpr>` -> `Write-GenAIOutput -Text <textExpr> -Color <colorExpr>`
- `Write-Host ""` (no color) -> `Write-GenAIOutput -Text ""`

**DO NOT TOUCH the four `Write-Host` occurrences that are LITERAL prompt text inside the `@'...'@` here-strings** (the contract/worked-example sent to the model). Those are string content, not executing calls. They are at (approximately) the lines containing: `- Show results by writing them (Write-Host, or just emit a string/object)...`, the JSON example `body` string, `Write-Host "Usage: /ask <question>"`, and `Write-Host $response.choices[0].message.content`. Leave them exactly as-is.

- [ ] **Step 1: Convert each EXECUTING Write-Host.** Apply the rule to every one of these (match on the file's actual text; they sit OUTSIDE any `@'...'@` block):

```
Write-Host "`n• Please provide a description of the feature you want.`n" -ForegroundColor Red
Write-Host ("• Could not resolve --example '" + $exampleUsed + "'; continuing without it.") -ForegroundColor Yellow
Write-Host "`n• Please describe the feature too (not just --example <command>).`n" -ForegroundColor Red
Write-Host "`n• Could not resolve the PowerGenAI module path. Is the module imported?`n" -ForegroundColor Red
Write-Host "`n• Public folder not found at: $publicPath`n" -ForegroundColor Red
Write-Host ""
Write-Host "`n• Designing feature [$FeatureName]..." -ForegroundColor DarkGray
Write-Host "• JSON mode: on (structured envelope)" -ForegroundColor DarkGray            (inside the if)
Write-Host "• JSON mode: unavailable, using the fence contract" -ForegroundColor DarkGray (inside the else)
Write-Host ("`n• Attempt $attempt of $maxAttempts...") -ForegroundColor DarkGray         (inside the if)
Write-Host "`n• Generating with the model (this can take a few seconds)..." -ForegroundColor DarkGray
Write-Host ("`n• Gateway error: " + $errMsg) -ForegroundColor Red
Write-Host ("• Gateway call failed (transport/proxy), not a code problem. ($apiFailures/$maxApiFailures)") -ForegroundColor Red
Write-Host "• Giving up after repeated gateway failures.`n" -ForegroundColor Red
Write-Host ("• Validation found $($issues.Count) issue(s). Asking the model to revise...") -ForegroundColor Yellow
Write-Host ("• Critique found " + $lastCritique.Count + " concern(s). Asking for one revision...") -ForegroundColor Yellow
Write-Host "`n• Validation passed. Review the generated feature:" -ForegroundColor Green
Write-Host ("-" * 60) -ForegroundColor DarkGray
Write-Host ("{0,4}: {1}" -f $lineNo, ($line -replace "`r", '')) -ForegroundColor Gray
Write-Host ("-" * 60) -ForegroundColor DarkGray
Write-Host ("• Command : /$command") -ForegroundColor Cyan
Write-Host ("• File    : " + (Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1'))) -ForegroundColor Cyan
Write-Host ("• WARNING : /$command already exists and WILL be overwritten.") -ForegroundColor Yellow   (inside the if)
Write-Host ("• NOTE    : " + $w) -ForegroundColor Yellow                                  (inside the foreach)
Write-Host ("• REVIEW  : " + $ci) -ForegroundColor Yellow                                 (inside the foreach)
Write-Host "• Overwrite diff (old - / new +):" -ForegroundColor Yellow
Write-Host ("    " + $dl) -ForegroundColor $col
Write-Host ("`n• Saved to: " + $targetPath) -ForegroundColor Green
Write-Host "• Type /reload to activate it.`n" -ForegroundColor Yellow
Write-Host ("• Try     : " + $testHint + "   (type it yourself - nothing runs automatically)") -ForegroundColor Cyan
Write-Host "`n• Aborted. Nothing was written.`n" -ForegroundColor Yellow
Write-Host "`n• Validation did not pass after $maxAttempts attempts - nothing was saved. Last issues:" -ForegroundColor Red
Write-Host ("    - " + $i) -ForegroundColor Red                                           (inside the foreach)
Write-Host ("• (Audit log write failed: " + $_.Exception.Message + ")") -ForegroundColor DarkYellow
```

Each becomes `Write-GenAIOutput -Text <the same text expression> -Color <the same color>` (and the bare `Write-Host ""` becomes `Write-GenAIOutput -Text ""`). Keep the surrounding `if`/`else`/`foreach` structure identical - only the call changes.

- [ ] **Step 2: Verify completeness.** Run:
```powershell
pwsh -NoProfile -Command "Set-Location 'C:\Users\jason\code\power-genai'; (Get-Content Public/New-GenAIFeature.ps1 | Select-String 'Write-Host').Count"
```
Expected: `4` - and all four must be the LITERAL prompt-text lines inside the here-strings (verify by eye: the `- Show results by writing them...` doc line, the JSON `body` example, `Write-Host \"Usage: /ask...`, and `Write-Host $response.choices[0].message.content`). If the count is not 4, an executing call was missed (or a literal was wrongly converted) - fix and re-run.

- [ ] **Step 3: Verify behavior unchanged.** The buildfeature e2e suite mocks `Write-Host`; the sink falls through to `Write-Host` when `genAITuiActive` is false (the test default), so the mocks still catch the output. Run `tests/Public.NewGenAIFeature.Tests.ps1` and `tests/Public.SetGenAIProvider.Tests.ps1` (the cli-provider e2e). If an assertion pinned an exact `Write-Host` call that is now `Write-GenAIOutput`-via-`Write-Host`, it should STILL match (same -Object/-ForegroundColor reach Write-Host). If any fails, report the exact assertion before changing it - do not weaken; adapt the ParameterFilter only if it referenced a parameter name the sink doesn't forward (it forwards -Object and -ForegroundColor, matching the originals).

- [ ] **Step 4: Full suite** `./build.ps1 -Task Test` (report exact; expect 390 = 385 + 5 from T1).

- [ ] **Step 5: Commit**
```powershell
git add Public/New-GenAIFeature.ps1
git commit -m "refactor: New-GenAIFeature emits through Write-GenAIOutput (safe to run uncaptured)"
```

---

### Task 3: TUI-gated spinner over the silent generation call

**Files:**
- Modify: `Public/New-GenAIFeature.ps1` (the generation try/catch only)

- [ ] **Step 1: Replace the generation block.** Find this EXACT block (the `Write-GenAIOutput` "Generating" line from Task 2 followed by the try/catch):

```powershell
        Write-GenAIOutput -Text "`n• Generating with the model (this can take a few seconds)..." -Color DarkGray

        # Transport failures are distinct from "the model wrote bad code": they must not
        # silently consume a validation attempt.
        $aiText = $null
        $gatewayHint = $null
        try {
            if ($jsonMode -and -not ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli')) {
                $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $httpBody
                $aiText = [string]$response.choices[0].message.content
            } else {
                $aiText = Invoke-GenAIBuildCall -Messages $buildMessages -Model $Model -Temperature $buildTemperature -MaxTokens $buildMaxTokens
            }
        } catch {
            $aiText = $null
            $errMsg = $_.Exception.Message
            try { $gatewayHint = Get-GenAIGatewayErrorHint -ErrorRecord $_ } catch { $gatewayHint = $null }
            if ($gatewayHint) { $errMsg = $gatewayHint.Hint }
            Write-GenAIOutput -Text ("`n• Gateway error: " + $errMsg) -Color Red
        }
```

Replace with:

```powershell
        Write-GenAIOutput -Text "`n• Generating with the model (this can take a few seconds)..." -Color DarkGray

        # Transport failures are distinct from "the model wrote bad code": they must not
        # silently consume a validation attempt.
        $aiText = $null
        $gatewayHint = $null
        # In the TUI, animate a spinner over the otherwise-silent generation. Stop it BEFORE any
        # render (the catch's error line; the success path's preview) per the spinner discipline.
        $genSpinner = $null
        if ($script:genAITuiActive -and $script:genAITuiState) {
            $genSpinner = Start-GenAISpinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3
        }
        try {
            if ($jsonMode -and -not ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli')) {
                $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $httpBody
                $aiText = [string]$response.choices[0].message.content
            } else {
                $aiText = Invoke-GenAIBuildCall -Messages $buildMessages -Model $Model -Temperature $buildTemperature -MaxTokens $buildMaxTokens
            }
        } catch {
            if ($genSpinner) { Stop-GenAISpinner -Job $genSpinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3; $genSpinner = $null }
            $aiText = $null
            $errMsg = $_.Exception.Message
            try { $gatewayHint = Get-GenAIGatewayErrorHint -ErrorRecord $_ } catch { $gatewayHint = $null }
            if ($gatewayHint) { $errMsg = $gatewayHint.Hint }
            Write-GenAIOutput -Text ("`n• Gateway error: " + $errMsg) -Color Red
        } finally {
            if ($genSpinner) { Stop-GenAISpinner -Job $genSpinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3; $genSpinner = $null }
        }
```

(The catch stops the spinner before its error render; the finally stops it on the success path before the preview renders. Both `Stop-GenAISpinner` calls are null-guarded. Classic mode never starts it - `$genSpinner` stays `$null`.)

- [ ] **Step 2: Verify.** Import smoke: `pwsh -NoProfile -Command "Import-Module 'C:\Users\jason\code\power-genai\PowerGenAI.psd1' -Force; Write-Output 'IMPORT OK'"`. Then `./build.ps1 -Task Test` - the buildfeature e2e runs with `genAITuiActive` false, so the spinner is never started and behavior is unchanged (expect 390; report exact).

- [ ] **Step 3: Commit**
```powershell
git add Public/New-GenAIFeature.ps1
git commit -m "feat: spinner over the silent buildfeature generation (TUI only)"
```

---

### Task 4: Uncaptured interactive dispatch

**Files:**
- Modify: `Public/Start-GenAIChat.ps1`, `Private/Invoke-GenAITuiLoop.ps1`
- Test: `tests/Public.StartGenAIChat.Tests.ps1`

- [ ] **Step 1: Failing/updated tests.** In `tests/Public.StartGenAIChat.Tests.ps1`, find the existing modal-list assertion (it currently asserts buildfeature IS in the modal list):
```powershell
            @($script:GenAITuiModalCommands) | Should -Contain 'buildfeature'
```
Replace it with:
```powershell
            @($script:GenAITuiModalCommands) | Should -Not -Contain 'buildfeature'
            @($script:genAIInteractiveCommands) | Should -Contain 'buildfeature'
```

- [ ] **Step 2: Run to verify failure** (genAIInteractiveCommands not set yet; modal list still contains buildfeature).

- [ ] **Step 3a: Start-GenAIChat.** Find:
```powershell
    $script:GenAITuiModalCommands = @('buildfeature')   # interactive flow: runs in a classic-screen modal so its preview + prompts render live and in order
```
Replace with:
```powershell
    $script:GenAITuiModalCommands = @()   # modal machinery retained (dormant) for future shell-out-only commands
    # Commands that run UNCAPTURED in the TUI so their progressive output streams live via
    # Write-GenAIOutput and their inline Read-GenAIPrompt prompts render in place.
    $script:genAIInteractiveCommands = @('buildfeature')
```

- [ ] **Step 3b: Invoke-GenAITuiLoop.** Find:
```powershell
                            elseif ($script:GenAISlashCommands.ContainsKey($cmdName)) {
                                $cmdInfo = $script:GenAISlashCommands[$cmdName]
                                if (@($script:GenAITuiModalCommands) -contains $cmdName) {
```
Replace with:
```powershell
                            elseif ($script:GenAISlashCommands.ContainsKey($cmdName)) {
                                $cmdInfo = $script:GenAISlashCommands[$cmdName]
                                if (@($script:genAIInteractiveCommands) -contains $cmdName) {
                                    # Uncaptured: the command renders itself live via Write-GenAIOutput
                                    # and prompts inline via Read-GenAIPrompt. No *>&1 buffering.
                                    try { & $cmdInfo.Action $cmdArgs }
                                    catch { Write-GenAIOutput -Text ("Command failed: " + $_) -Color 'Red' }
                                    $script:genAITuiForceRepaint = $true
                                }
                                elseif (@($script:GenAITuiModalCommands) -contains $cmdName) {
```

(Everything from `Invoke-GenAITuiModal ...` onward is unchanged - the modal branch becomes an `elseif` after the new interactive branch.)

- [ ] **Step 4: Verify.** `tests/Public.StartGenAIChat.Tests.ps1` green; import smoke OK; `./build.ps1 -Task Test` full green (expect 390; report exact).

- [ ] **Step 5: Commit**
```powershell
git add Public/Start-GenAIChat.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Public.StartGenAIChat.Tests.ps1
git commit -m "feat: buildfeature dispatches uncaptured in the TUI (streams via the sink); modal dormant"
```

---

### Task 5: Docs + full CI

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: CLAUDE.md.** In the TUI architecture bullet, find the phrase describing the modal:
```
`Invoke-GenAITuiModal` shell-out retained for future interactive commands; /buildfeature now prompts in-TUI via `Read-GenAIPrompt`
```
Replace with:
```
`Invoke-GenAITuiModal` shell-out retained (dormant) for future shell-out-only commands; /buildfeature now streams fully in-TUI - it runs uncaptured and emits via `Write-GenAIOutput` (the dual-mode sink: TUI buffer when active, Write-Host otherwise) with a generation spinner and inline `Read-GenAIPrompt` prompts
```

- [ ] **Step 2: Full CI** `./build.ps1 -Task CI`: lint at the 5-finding/0-error baseline (no new functions trip rules - Write-GenAIOutput uses an approved verb and changes no system state; if anything new appears, suppress per the established attribute pattern with a truthful justification and report). ALL tests pass (report exact; expect 390).

- [ ] **Step 3: Commit**
```powershell
git add CLAUDE.md
git commit -m "docs: buildfeature streams in-TUI via Write-GenAIOutput; modal dormant"
```

- [ ] **Step 4: Include this VERBATIM smoke note in your report:**
```
buildfeature-in-TUI smoke (Windows Terminal, pwsh 7.6, after refreshing the installed copy):
  /provider claude  (or stark)
  /buildfeature a tool that accepts a file path and analyzes the file with the AI
EXPECT: NO drop to classic. The "Designing/Generating" lines stream in; a braille spinner
animates during generation; the numbered preview renders in the viewport; the function-name
and y/N prompts appear inline in the input row with the preview visible above; on y it saves
and the TUI continues. Classic mode (/classic then the same) behaves exactly as before.
```

---

## Plan self-review (done at write time)

- **Spec coverage:** sink §1 -> T1; uncaptured dispatch §2 -> T4; buildfeature conversion + spinner §3 -> T2 (output) + T3 (spinner). ACs: 1 -> T5; 2 -> T1 tests; 3 -> T2 grep-proof (4 literal Write-Host remain); 4 -> T4 (set membership + branch); 5 -> T3; 6 -> T2/T3 e2e green + classic-unchanged-by-construction (sink falls through); 7 -> T5.
- **Placeholders:** none. T2 is a mechanical sweep with the explicit EXEC list + the literal-exclusion + a count-verification (4); not 30 diff blocks, but deterministic and verifiable.
- **Type consistency:** the sink signature `Write-GenAIOutput -Text -Color` is used identically in T2's conversion, T3's gateway-error line, and T4's dispatch catch; `$script:genAIInteractiveCommands` set in T4-3a, read in T4-3b and asserted in T4-1; the spinner Row/Col (`Height-1`, `3`) matches the chat-turn sites; `$script:genAITuiState`/`genAITuiPrevRows`/`genAITuiActive` names match the loop's published state.
- **Suite arithmetic:** 385 + 5 (T1) = 390; T2-T5 add no tests (T4 edits an existing assertion). Expected 390; verify against the actual run and reconcile if different.

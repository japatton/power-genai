# CC-Polish 2: Live Status Line + Document-Touch Feedback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The thinking spinner becomes a Claude-Code-style live status (`⠙ Distilling... (12s)`, cycling verbs, elapsed seconds), and every AI-driven file write announces itself per file (`● Update(path) · 42 lines`).

**Architecture:** Pure, tested formatters (`Get-GenAIActivityVerbs`/`Format-GenAIActivityStatus`, `Format-GenAIWriteAnnounce`); the spinner ThreadJob (CI-untested, per convention) inlines the same composition with a width clamp so it can never wrap the console; the three existing write sites gain a pre-write existence probe + a per-file announce loop. No behavior beyond presentation.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** New files **pure ASCII** — glyphs via `[char]0xNNNN` only (`[char]0x25CF` dot, `[char]0x00B7` middle dot). Verify 0 non-ASCII bytes in new files.
- **No execution, no AI calls, no new gates, no new writes** — status text + announce lines for writes that ALREADY happen. The gated pipelines themselves are untouched (same prompts, same gates, same audit).
- **Spinner contract preserved:** same start/stop discipline (stopped before any main-thread render), same `POWERGENAI_NOANIM`/capability gating, same sync-output brackets, same row/col. Only the text and its clamped width change. The ThreadJob cannot call module functions — it receives the verbs via `-ArgumentList` and inlines the composition; the pure formatter is the tested single source of intent (this duplication is deliberate and documented).
- **Console-wrap guard (mandatory):** the job's status text is truncated-then-padded to a `MaxLen` computed by the CALLER as `[Math]::Max(11, [Math]::Min(34, <frame width> - 4))`, and `Stop-GenAISpinner` blanks that same length — writing past the last column would wrap and smear a row.
- Announce lines ride `Write-GenAIOutput` with `-Color 'Green'` (matching each site's adjacent summary line). The existing count-summary lines STAY.
- Subagent task commits omit the Co-Authored-By trailer. No `--no-verify`.

---

## File Structure

- **Create** `Private/Get-GenAIActivityStatus.ps1` — `Get-GenAIActivityVerbs` + `Format-GenAIActivityStatus` (pure).
- **Create** `Private/Format-GenAIWriteAnnounce.ps1` — the per-file announce formatter (pure).
- **Modify** `Private/Start-GenAISpinner.ps1` — job text + `-MaxLen`; `Stop-GenAISpinner` `-Len`.
- **Modify** `Private/Invoke-GenAITuiLoop.ps1` — the 7 spinner call sites pass the computed length.
- **Modify** `Public/Invoke-GenAIApply.ps1`, `Public/Set-GenAITask.ps1`, `Private/Invoke-GenAIApplyFromInstruction.ps1` — existence probe + announce loop.
- **Tests** `tests/Private.ActivityStatus.Tests.ps1` (new), `tests/Private.WriteAnnounce.Tests.ps1` (new).
- **Modify** `CLAUDE.md` (Task 2).

---

## Task 1: Activity verbs + status formatter + spinner upgrade

**Files:** Create `Private/Get-GenAIActivityStatus.ps1`, `tests/Private.ActivityStatus.Tests.ps1`. Modify `Private/Start-GenAISpinner.ps1`, `Private/Invoke-GenAITuiLoop.ps1` (spinner call sites only).

**Interfaces:**
- Produces: `Get-GenAIActivityVerbs` → `[string[]]` (8 verbs); `Format-GenAIActivityStatus -Verbs <string[]> -Seconds <int>` → `"<Verb>... (<N>s)"` where the verb advances every 4 seconds, wrapping.

- [ ] **Step 1: Write the failing tests** — create `tests/Private.ActivityStatus.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Activity status (thinking verbs)' {
    It 'ships eight distinct verbs, Thinking first' {
        InModuleScope PowerGenAI {
            $v = @(Get-GenAIActivityVerbs)
            $v.Count | Should -Be 8
            $v[0] | Should -Be 'Thinking'
            ($v | Sort-Object -Unique).Count | Should -Be 8
        }
    }
    It 'formats verb + elapsed and advances the verb every 4 seconds, wrapping' {
        InModuleScope PowerGenAI {
            $v = @(Get-GenAIActivityVerbs)
            Format-GenAIActivityStatus -Verbs $v -Seconds 0  | Should -Be 'Thinking... (0s)'
            Format-GenAIActivityStatus -Verbs $v -Seconds 3  | Should -Be 'Thinking... (3s)'
            Format-GenAIActivityStatus -Verbs $v -Seconds 4  | Should -Be ($v[1] + '... (4s)')
            Format-GenAIActivityStatus -Verbs $v -Seconds 31 | Should -Be ($v[7] + '... (31s)')
            Format-GenAIActivityStatus -Verbs $v -Seconds 32 | Should -Be 'Thinking... (32s)'   # wraps
        }
    }
    It 'clamps negative seconds to zero' {
        InModuleScope PowerGenAI {
            Format-GenAIActivityStatus -Verbs @(Get-GenAIActivityVerbs) -Seconds -5 | Should -Be 'Thinking... (0s)'
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ActivityStatus.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Implement the pure pieces** — create `Private/Get-GenAIActivityStatus.ps1`:

```powershell
function Get-GenAIActivityVerbs {
    <#
    .SYNOPSIS
        The thinking-status verb cycle (data): what the spinner says while the model works.
    .DESCRIPTION
        Single source for the Claude-Code-style activity verbs. The spinner ThreadJob receives this
        array via -ArgumentList (thread jobs cannot call module functions) and composes the same
        string Format-GenAIActivityStatus defines - the formatter is the tested contract. Pure.
    .EXAMPLE
        $verbs = Get-GenAIActivityVerbs
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param()
    return @('Thinking', 'Reasoning', 'Composing', 'Distilling', 'Weaving', 'Pondering', 'Synthesizing', 'Brewing')
}

function Format-GenAIActivityStatus {
    <#
    .SYNOPSIS
        Composes the live thinking status: '<Verb>... (<N>s)', verb advancing every 4 seconds.
    .DESCRIPTION
        Pure contract for the spinner's status text (the ThreadJob inlines this same composition).
        The verb index is floor(Seconds/4) modulo the verb count; negative seconds clamp to 0.
    .PARAMETER Verbs
        The verb cycle (Get-GenAIActivityVerbs).
    .PARAMETER Seconds
        Elapsed whole seconds since the turn started.
    .EXAMPLE
        Format-GenAIActivityStatus -Verbs (Get-GenAIActivityVerbs) -Seconds 12
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string[]]$Verbs, [int]$Seconds)
    if ($Seconds -lt 0) { $Seconds = 0 }
    $verb = $Verbs[[int][Math]::Floor($Seconds / 4) % [Math]::Max(1, $Verbs.Count)]
    return ($verb + '... (' + $Seconds + 's)')
}
```

- [ ] **Step 4: Run it, verify it passes** (the Step 2 command).

- [ ] **Step 5: Upgrade the spinner job** — in `Private/Start-GenAISpinner.ps1`:

(a) Add a `-MaxLen` parameter after `-Col`:

```powershell
        [Parameter(Mandatory = $true)][int]$Row,
        [Parameter(Mandatory = $true)][int]$Col,
        [int]$MaxLen = 24
```

(b) Replace the job body (currently the `$frames = ...` line through the closing `-ArgumentList $Row, $Col, $frames`):

```powershell
    $frames = @(0..9 | ForEach-Object { Get-GenAISpinnerFrame -Index $_ })
    $verbs = @(Get-GenAIActivityVerbs)
    if ($MaxLen -lt 11) { $MaxLen = 11 }
    return Start-ThreadJob -ScriptBlock {
        param($Row, $Col, $Frames, $Verbs, $StartTicks, $MaxLen)
        $e = [char]27
        $i = 0
        while ($true) {
            $f = $Frames[$i % 10]
            $sec = [int](([DateTime]::UtcNow.Ticks - $StartTicks) / 10000000)
            if ($sec -lt 0) { $sec = 0 }
            # Inlines the Format-GenAIActivityStatus contract (thread jobs cannot call module functions).
            $verb = $Verbs[[int][Math]::Floor($sec / 4) % $Verbs.Count]
            $txt = ($f + ' ' + $verb + '... (' + $sec + 's)')
            if ($txt.Length -gt $MaxLen) { $txt = $txt.Substring(0, $MaxLen) }
            $txt = $txt.PadRight($MaxLen)
            [Console]::Write("$e[?2026h$e[" + $Row + ';' + $Col + "H$e[96m" + $txt + "$e[0m$e[?2026l")
            $i++
            Start-Sleep -Milliseconds 80
        }
    } -ArgumentList $Row, $Col, $frames, $verbs, ([DateTime]::UtcNow.Ticks), $MaxLen
```

(c) `Stop-GenAISpinner`: add `[int]$Len = 24` after `-Col`, and change the blank line `(' ' * 11)` → `(' ' * [Math]::Max(11, $Len))`. Update both CBH `.DESCRIPTION`s to mention the verb/elapsed status and the clamped width.

- [ ] **Step 6: Pass the computed length at every call site** — in `Private/Invoke-GenAITuiLoop.ps1` there are exactly 7 spinner calls (lines ~78, ~210, ~215, ~228, ~233, ~255, ~260 — locate by content, the line numbers may drift). Append to each `Start-GenAISpinner -Row ... -Col 3`:

```powershell
 -MaxLen ([Math]::Max(11, [Math]::Min(34, [int]$state.Width - 4)))
```

and to each `Stop-GenAISpinner ... -Col 3` the same expression as `-Len (...)`. NOTE: the ~line-78 site lives in a closure that references `$script:genAITuiState` (not `$state`) — there use `[int]$script:genAITuiState.Width - 4`. All 7 sites, uniformly.

- [ ] **Step 7: Verify** — module imports (`Import-Module ./PowerGenAI.psd1 -Force` → ok), the new test file passes, and run the loop-adjacent suites you can: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ActivityStatus.Tests.ps1 -Output Detailed"`. The spinner job itself is the CI-untested layer (do not add tests for it). Confirm both edited Private files remain pure ASCII.

- [ ] **Step 8: Commit**

```bash
git add Private/Get-GenAIActivityStatus.ps1 Private/Start-GenAISpinner.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Private.ActivityStatus.Tests.ps1
git commit -m "feat(tui): live thinking status - cycling verbs + elapsed seconds (width-clamped)"
```

---

## Task 2: Per-file write announces at the three write sites

**Files:** Create `Private/Format-GenAIWriteAnnounce.ps1`, `tests/Private.WriteAnnounce.Tests.ps1`. Modify `Public/Invoke-GenAIApply.ps1`, `Public/Set-GenAITask.ps1`, `Private/Invoke-GenAIApplyFromInstruction.ps1`, `CLAUDE.md`.

**Interfaces:**
- Produces: `Format-GenAIWriteAnnounce -Path <string> -Existed <bool> -Lines <int>` → `"  ● Update(<path>) · <N> lines"` (dot `[char]0x25CF`, middle dot `[char]0x00B7`; `Write` when the file didn't exist; the ` · N lines` tail omitted when `Lines -le 0`).

- [ ] **Step 1: Write the failing tests** — create `tests/Private.WriteAnnounce.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAIWriteAnnounce' {
    It 'announces an update to an existing file with its line count' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIWriteAnnounce -Path 'Public/Thing.ps1' -Existed $true -Lines 42
            $s | Should -Be ('  ' + [char]0x25CF + ' Update(Public/Thing.ps1) ' + [char]0x00B7 + ' 42 lines')
        }
    }
    It 'announces a new file as Write' {
        InModuleScope PowerGenAI {
            Format-GenAIWriteAnnounce -Path 'a.txt' -Existed $false -Lines 3 |
                Should -Be ('  ' + [char]0x25CF + ' Write(a.txt) ' + [char]0x00B7 + ' 3 lines')
        }
    }
    It 'omits the line tail when the count is unknown' {
        InModuleScope PowerGenAI {
            Format-GenAIWriteAnnounce -Path 'b.txt' -Existed $true -Lines 0 |
                Should -Be ('  ' + [char]0x25CF + ' Update(b.txt)')
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails** (command as in Task 1 Step 2, path `./tests/Private.WriteAnnounce.Tests.ps1`).

- [ ] **Step 3: Implement the formatter** — create `Private/Format-GenAIWriteAnnounce.ps1`:

```powershell
function Format-GenAIWriteAnnounce {
    <#
    .SYNOPSIS
        One Claude-Code-style per-file write announcement: '  <dot> Update(<path>) <mid> <N> lines'.
    .DESCRIPTION
        Pure presentation for files the gated apply pipelines have ALREADY written (the write itself
        is unchanged and stays human-gated). 'Write' for a new file, 'Update' for an existing one;
        the line-count tail is omitted when unknown (Lines <= 0).
    .PARAMETER Path
        Repo-relative path as written.
    .PARAMETER Existed
        Whether the file existed before the write.
    .PARAMETER Lines
        Line count of the new content (0 = unknown).
    .EXAMPLE
        Format-GenAIWriteAnnounce -Path 'Public/Thing.ps1' -Existed $true -Lines 42
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path, [bool]$Existed, [int]$Lines)
    $dot = [char]0x25CF
    $mid = [char]0x00B7
    $verb = if ($Existed) { 'Update' } else { 'Write' }
    $tail = if ($Lines -gt 0) { ' ' + $mid + ' ' + $Lines + ' lines' } else { '' }
    return ('  ' + $dot + ' ' + $verb + '(' + $Path + ')' + $tail)
}
```

- [ ] **Step 4: Run it, verify it passes.**

- [ ] **Step 5: Wire the three sites.** At each site, insert the existence probe IMMEDIATELY BEFORE the `Write-GenAIApplyChangeSet` call and the announce loop IMMEDIATELY AFTER the `$written = ...` line. Locate by content (line numbers may drift):

**(a) `Public/Invoke-GenAIApply.ps1`** — around `$written = Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes`:

```powershell
        $existedBefore = @{}
        foreach ($c in @($changes)) { $existedBefore[[string]$c.Path] = (Test-Path -LiteralPath (Join-Path $work ([string]$c.Path -replace '/', '\'))) }
        $written = Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes
        foreach ($p in @($written)) {
            $chg = @($changes | Where-Object { [string]$_.Path -eq [string]$p })[0]
            $lineCount = if ($chg) { @(((([string]$chg.Content) -replace "`r`n", "`n")) -split "`n").Count } else { 0 }
            Write-GenAIOutput -Text (Format-GenAIWriteAnnounce -Path ([string]$p) -Existed ([bool]$existedBefore[[string]$p]) -Lines $lineCount) -Color 'Green'
        }
```

(The following `Add-GenAIApplyAuditRecord` and the `"* Applied N file(s)..."` summary line stay exactly as they are.)

**(b) `Public/Set-GenAITask.ps1`** — around `$written = @(Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes)` (the step-apply path): same probe before, same announce loop after (the working dir variable is `$work` there too). `Set-GenAITaskStepOutcome` and the `"• Applied step N (M file(s))."` line stay.

**(c) `Private/Invoke-GenAIApplyFromInstruction.ps1`** — around `$written = @(Write-GenAIApplyChangeSet -WorkingDir $WorkingDir -Changes $changes)`: same probe before (working dir variable is `$WorkingDir`), same announce loop after, BEFORE the `return @{ Outcome = 'applied'; Written = @($written) }`.

- [ ] **Step 6: Sweep the pipelines' tests, then full suite + lint**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Apply.Tests.ps1,./tests/Public.TaskStep.Tests.ps1,./tests/Public.TaskRunAll.Tests.ps1,./tests/Public.TaskVerify.Tests.ps1 -Output Detailed"` (adjust to the actual apply/task test filenames present — `ls tests/ | grep -iE 'apply|task'`). New announce lines are ADDITIVE output; a failure that counts `Write-GenAIOutput` invocations with `-Exactly` may need its count updated (document any such change; behavior assertions must not weaken). Then `./build.ps1 -Task Test` → 0 failed; `./build.ps1 -Task Lint` → 0 errors.

- [ ] **Step 7: CLAUDE.md** — in the TUI bullet where the spinner is mentioned ("a braille spinner ... covers the dead air"), amend to note it now shows cycling activity verbs + elapsed seconds; in the git-sessions/AI-apply description (the `/apply` bullet), add a short phrase that each written file is announced per-file (`Update(path) · N lines`). Two concise phrases, nothing else.

- [ ] **Step 8: Commit**

```bash
git add Private/Format-GenAIWriteAnnounce.ps1 tests/Private.WriteAnnounce.Tests.ps1 Public/Invoke-GenAIApply.ps1 Public/Set-GenAITask.ps1 Private/Invoke-GenAIApplyFromInstruction.ps1 CLAUDE.md tests/<any updated test files>
git commit -m "feat(apply): per-file write announces - Update(path) with line counts (CC-style)"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** verbs + elapsed status via pure formatter + job upgrade (Task 1) → spec SP2 ¶1 (the braille frame plays the sparkle role — deliberate refinement, noted); width clamp (Task 1) → the spec's "same row/brackets/gating; visual text only" made safe; per-file announces at the three sites with probe+count (Task 2) → spec SP2 ¶2; count summaries retained → spec ("which stays"). No new commands/env vars → README untouched by design; CLAUDE.md phrases only.

**Placeholder scan:** none — all code verbatim; the two "locate by content" instructions cite the exact anchor lines; the test-filename `ls` fallback is verification, not deferral.

**Type consistency:** `Format-GenAIActivityStatus -Verbs [string[]] -Seconds [int]` matches the job's inlined composition (same floor/modulo/format — asserted by the tests' exact-string expectations); `Format-GenAIWriteAnnounce -Path/-Existed/-Lines` matches all three call sites; `$changes` entries are `@{ Path; Content }` at every site (the shared apply pipeline's shape); `Start-GenAISpinner -MaxLen`/`Stop-GenAISpinner -Len` defaults (24) keep un-updated callers safe (≤ the old 11-cell blank? No — default Len 24 blanks MORE than 11, safe; default MaxLen 24 fits any ≥30-col terminal, and all real callers pass the computed value).

# Approved Auto-Verify (Orchestrator SP4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the first execution capability — run the human-fixed `VerifyCommand` behind three gates, and on failure auto-iterate a capped, fully-gated fix loop — wired into `/task run` (auto after a step apply) and a standalone `/task verify`.

**Architecture:** Execution is gated by `Test-GenAIVerifyGate` (env flag + per-task `VerifyEnabled` + a per-session typed confirm) and performed by ONE sink `Invoke-GenAIVerifyCommand` (isolated child `pwsh`, capture + exit code + timeout). `Invoke-GenAITaskVerify` runs verify and, on failure, loops: `Build-GenAIVerifyFixInstruction` → `Invoke-GenAIApplyFromInstruction` (a fresh helper that runs SP3's generate→PS-gate→diff→gated-write pipeline) → re-verify, capped at 3. Off by default; the AI never authors the command; all writes stay human-gated.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** UTF-8, BOM optional — no encoding churn.
- **EXECUTION GOVERNANCE (the charter of this sub-project):** the ONLY thing ever executed is
  `$task.VerifyCommand` (human-authored — never AI-constructed or edited), only via the single sink
  `Invoke-GenAIVerifyCommand`, only when **all three gates** hold (`$env:POWERGENAI_ENABLE_VERIFY` truthy +
  task `VerifyEnabled` + per-session typed `run` confirm). Off by default. AI output in the loop is **code**,
  written only on the human `y` (never executed by us). Every enable/disable/confirm/run/pass/fail audited.
  Ships to IL5 with the env flag **unset**.
- **Model id** via `task.Model ?? $script:genAIActiveModel ?? (Get-GenAIDefaultModel)`; the only model call is
  `Invoke-GenAIBuildCall`.
- **Reuse `/apply` + git helpers as-is** (`Get-GenAIApplyContext`, `Build-GenAIApplyMessages`,
  `ConvertFrom-GenAIApplyResponse`, `Get-GenAIApplyCritique`, `Test-GenAIApplyPowerShell`,
  `Get-/Format-GenAIGitDiffLine`, `Write-GenAIApplyChangeSet`, `Test-GenAIGitRepo`, `Add-GenAIGitFile`,
  `New-GenAIGitCommit`) and the task-store helpers (`Set-GenAITaskState`, `Save-GenAITask`,
  `Add-GenAITaskAuditRecord`, `Set-GenAITaskStepStatus`, `Set-GenAITaskStepOutcome`) — do not fork them.
- **Env vars:** `POWERGENAI_ENABLE_VERIFY` (gate; truthy = on, off/0/false/no = off), `POWERGENAI_VERIFY_TIMEOUT_SEC` (default 300), `POWERGENAI_VERIFY_MAX_ROUNDS` (default 3).
- **Pure helpers never mutate input.** `•` (U+2022) bullet glyph kept. Subagent task commits omit the trailer.
- **Deferred (noted, not done here):** refactoring SP3's `Invoke-GenAITaskStep` to share
  `Invoke-GenAIApplyFromInstruction`. This branch adds the shared helper for the fix loop but leaves SP3's
  inline pipeline untouched to avoid destabilizing shipped code in an execution-sensitive change.

---

## File Structure

- Modify: `Private/New-GenAITaskRecord.ps1`, `Private/Import-GenAITask.ps1`, `Private/Set-GenAITaskState.ps1` (add `VerifyEnabled`).
- Create: `Private/Test-GenAIVerifyGate.ps1`, `Private/Invoke-GenAIVerifyCommand.ps1`, `Private/Build-GenAIVerifyFixInstruction.ps1`, `Private/Invoke-GenAIApplyFromInstruction.ps1`.
- Modify: `Public/Set-GenAITask.ps1` (new `Invoke-GenAITaskVerify`; `verify` dispatcher case; `/task new` prompt; `/task run` post-apply hook; help/usage/CBH).
- Modify: `Public/Start-GenAIChat.ps1` (startup "execution ENABLED" notice).
- Modify: `CLAUDE.md`.
- Create tests: `tests/Private.TaskRecord.Tests.ps1` (extend), `tests/Private.VerifyGate.Tests.ps1`, `tests/Private.VerifyCommand.Tests.ps1`, `tests/Private.VerifyFixInstruction.Tests.ps1`, `tests/Private.ApplyFromInstruction.Tests.ps1`, `tests/Public.TaskVerify.Tests.ps1`.

The loader auto-dot-sources `Private\*.ps1`; exports are by Public-file basename — new private helpers stay internal, no manifest edits.

---

## Task 1: Thread `VerifyEnabled` through the Task record

**Files:** Modify `Private/New-GenAITaskRecord.ps1`, `Private/Import-GenAITask.ps1`, `Private/Set-GenAITaskState.ps1`. Test: `tests/Private.TaskVerifyEnabled.Tests.ps1` (new).

**Interfaces:** the Task record gains `VerifyEnabled` (`[bool]`, default `$false`), carried by create / import / state-copy and round-tripped by save (which serializes the whole hashtable).

- [ ] **Step 1: Write the failing test** — create `tests/Private.TaskVerifyEnabled.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'VerifyEnabled field' {
    It 'New-GenAITaskRecord defaults VerifyEnabled to $false' {
        InModuleScope PowerGenAI {
            (New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-07-02T00:00:00').VerifyEnabled | Should -BeFalse
        }
    }
    It 'New-GenAITaskRecord honors -VerifyEnabled' {
        InModuleScope PowerGenAI {
            (New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -VerifyEnabled $true -Now '2026-07-02T00:00:00').VerifyEnabled | Should -BeTrue
        }
    }
    It 'round-trips VerifyEnabled through Save/Import' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            $rec = New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -VerifyEnabled $true -Now '2026-07-02T00:00:00'
            Save-GenAITask -Root $root -Task $rec
            (Import-GenAITask -Name 'v' -Root $root).VerifyEnabled | Should -BeTrue
        }
    }
    It 'Set-GenAITaskState preserves VerifyEnabled' {
        InModuleScope PowerGenAI {
            $rec = New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -VerifyEnabled $true -Now '2026-07-02T00:00:00'
            (Set-GenAITaskState -Task $rec -Status 'active' -Now '2026-07-02T01:00:00').VerifyEnabled | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TaskVerifyEnabled.Tests.ps1 -Output Detailed"`
Expected: FAIL — `New-GenAITaskRecord` has no `-VerifyEnabled`; the field is absent from records.

- [ ] **Step 3: Add the param + field to `New-GenAITaskRecord.ps1`**

Add a parameter (after `-Role`):
```powershell
        [bool]$VerifyEnabled = $false,
```
And in the returned hashtable, add `VerifyEnabled` (e.g. after `Role = $Role`):
```powershell
        Status = 'new'; Model = $Model; Provider = $Provider; Role = $Role; VerifyEnabled = $VerifyEnabled
```

- [ ] **Step 4: Carry it in `Import-GenAITask.ps1`**

In the returned record hashtable, add (after `Role = [string]$obj.Role`):
```powershell
        VerifyEnabled = [bool]$obj.VerifyEnabled
```

- [ ] **Step 5: Carry it in `Set-GenAITaskState.ps1`**

In the returned copy hashtable, add (after `Role = [string]$Task.Role`):
```powershell
        VerifyEnabled = [bool]$Task.VerifyEnabled
```

- [ ] **Step 6: Run it, verify it passes**

Run the Step 2 command → PASS (4/4). Also run `tests/Private.TaskRecord.Tests.ps1`, `tests/Private.TaskStore.Tests.ps1`, `tests/Private.TaskState.Tests.ps1` to confirm no regression.

- [ ] **Step 7: Commit**

```powershell
git add Private/New-GenAITaskRecord.ps1 Private/Import-GenAITask.ps1 Private/Set-GenAITaskState.ps1 tests/Private.TaskVerifyEnabled.Tests.ps1
git commit -m "feat(task): add VerifyEnabled field to the Task record"
```

---

## Task 2: `Test-GenAIVerifyGate` (pure gate evaluator)

**Files:** Create `Private/Test-GenAIVerifyGate.ps1`. Test: `tests/Private.VerifyGate.Tests.ps1`.

**Interfaces:** `Test-GenAIVerifyGate -Task <hashtable>` → `@{ Allowed=<bool>; Reason=<'env'|'task'|'nocmd'|'ok'> }`. Reads `$env:POWERGENAI_ENABLE_VERIFY` and the task's `VerifyEnabled`/`VerifyCommand`. The per-session confirm is NOT here (it prompts + mutates session state — handled in the action).

- [ ] **Step 1: Write the failing test** — create `tests/Private.VerifyGate.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Test-GenAIVerifyGate' {
    BeforeEach { $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY }
    AfterEach  { $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag }
    It 'blocks with reason env when the flag is unset' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = ''
            $r = Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = 'x' }
            $r.Allowed | Should -BeFalse; $r.Reason | Should -Be 'env'
        }
    }
    It 'blocks with reason task when the task is not verify-enabled' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            $r = Test-GenAIVerifyGate -Task @{ VerifyEnabled = $false; VerifyCommand = 'x' }
            $r.Allowed | Should -BeFalse; $r.Reason | Should -Be 'task'
        }
    }
    It 'blocks with reason nocmd when there is no verify command' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            $r = Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = '' }
            $r.Allowed | Should -BeFalse; $r.Reason | Should -Be 'nocmd'
        }
    }
    It 'allows when all three conditions hold' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            (Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = './build.ps1' }).Allowed | Should -BeTrue
        }
    }
    It 'treats off/0/false as disabled' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '0'
            (Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = 'x' }).Reason | Should -Be 'env'
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails** — `CommandNotFoundException`.

- [ ] **Step 3: Implement** — create `Private/Test-GenAIVerifyGate.ps1`:

```powershell
function Test-GenAIVerifyGate {
    <#
    .SYNOPSIS
        Evaluates whether the human-fixed VerifyCommand may run (the env + per-task gates), or why not.
    .DESCRIPTION
        Pure over its inputs (reads $env:POWERGENAI_ENABLE_VERIFY only). Returns
        @{ Allowed; Reason } where Reason is 'env' (box flag off), 'task' (task not verify-enabled),
        'nocmd' (no verify command), or 'ok'. The per-session typed confirmation is enforced by the caller,
        not here. Never runs anything.
    .PARAMETER Task
        The task record hashtable (uses VerifyEnabled + VerifyCommand).
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $flag = [string]$env:POWERGENAI_ENABLE_VERIFY
    $envOn = (-not [string]::IsNullOrWhiteSpace($flag)) -and ($flag -notin @('0', 'false', 'False', 'no', 'off', 'Off', 'No', 'FALSE'))
    if (-not $envOn) { return @{ Allowed = $false; Reason = 'env' } }
    if (-not [bool]$Task.VerifyEnabled) { return @{ Allowed = $false; Reason = 'task' } }
    if ([string]::IsNullOrWhiteSpace([string]$Task.VerifyCommand)) { return @{ Allowed = $false; Reason = 'nocmd' } }
    return @{ Allowed = $true; Reason = 'ok' }
}
```

- [ ] **Step 4: Run it, verify it passes** (5/5).

- [ ] **Step 5: Commit**

```powershell
git add Private/Test-GenAIVerifyGate.ps1 tests/Private.VerifyGate.Tests.ps1
git commit -m "feat(task): Test-GenAIVerifyGate - env + per-task verify enablement gate"
```

---

## Task 3: `Invoke-GenAIVerifyCommand` (the isolated child-pwsh execution sink)

**Files:** Create `Private/Invoke-GenAIVerifyCommand.ps1`. Test: `tests/Private.VerifyCommand.Tests.ps1`.

**Interfaces:** `Invoke-GenAIVerifyCommand -Command <str> -WorkingDir <str> [-TimeoutSec <int>]` →
`@{ Passed=<bool>; ExitCode=<int>; Output=<str>; TimedOut=<bool> }`. Spawns `pwsh -NoProfile -NonInteractive -Command <Command>` in `WorkingDir`, captures stdout+stderr, kills on timeout. **Callers pass only `$task.VerifyCommand`.**

**NOTE on testing:** these tests DO spawn real child `pwsh` processes running trivial, deterministic commands (`exit 0`, `exit 3`, `Write-Output`, `Start-Sleep`). This is a deliberate, justified exception to the "no real host" convention — it is the only way to test the sink, the commands are hermetic (no network, no host state, uses the test runtime's own `pwsh`), and the sink is the riskiest new code. If the reviewer prefers, these can be downgraded to intentionally-untested (like `Invoke-LatencyTest`); flag it rather than silently dropping coverage.

- [ ] **Step 1: Write the failing test** — create `tests/Private.VerifyCommand.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAIVerifyCommand (spawns real child pwsh)' {
    It 'reports Passed for a zero exit' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIVerifyCommand -Command 'exit 0' -WorkingDir $TestDrive
            $r.Passed | Should -BeTrue; $r.ExitCode | Should -Be 0; $r.TimedOut | Should -BeFalse
        }
    }
    It 'reports not-Passed and the exit code for a nonzero exit' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIVerifyCommand -Command 'exit 3' -WorkingDir $TestDrive
            $r.Passed | Should -BeFalse; $r.ExitCode | Should -Be 3; $r.TimedOut | Should -BeFalse
        }
    }
    It 'captures command output' {
        InModuleScope PowerGenAI {
            (Invoke-GenAIVerifyCommand -Command 'Write-Output MARKER_XYZ' -WorkingDir $TestDrive).Output | Should -Match 'MARKER_XYZ'
        }
    }
    It 'times out and kills a long-running command' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIVerifyCommand -Command 'Start-Sleep -Seconds 30' -WorkingDir $TestDrive -TimeoutSec 1
            $r.TimedOut | Should -BeTrue; $r.Passed | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails** — `CommandNotFoundException`.

- [ ] **Step 3: Implement** — create `Private/Invoke-GenAIVerifyCommand.ps1`:

```powershell
function Invoke-GenAIVerifyCommand {
    <#
    .SYNOPSIS
        Runs the human-fixed VerifyCommand in an isolated child pwsh; captures output + exit code; times out.
    .DESCRIPTION
        Spawns `pwsh -NoProfile -NonInteractive -Command <Command>` as a child process in -WorkingDir,
        capturing combined stdout+stderr, waiting up to -TimeoutSec (default 300, or
        $env:POWERGENAI_VERIFY_TIMEOUT_SEC) and killing the process tree on timeout. Returns
        @{ Passed; ExitCode; Output; TimedOut } with Passed = (ExitCode 0 and not TimedOut).
    .PARAMETER Command
        The command line to run. SECURITY (IL5): callers MUST pass ONLY the task's human-fixed VerifyCommand,
        never AI/model output - this is the one approved execution point (see the orchestrator governance).
    .PARAMETER WorkingDir
        Directory to run in.
    .PARAMETER TimeoutSec
        Hard timeout; <=0 uses $env:POWERGENAI_VERIFY_TIMEOUT_SEC or 300.
    .NOTES
        PowerShell 7.6+. Private (not exported). The real process spawn is intentionally CI-untested where
        mocked; direct tests exercise trivial hermetic commands only.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Runs ONLY the human-fixed VerifyCommand (never model output); the flagged, audited orchestrator execution point.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [int]$TimeoutSec = 0
    )
    if ($TimeoutSec -le 0) {
        $TimeoutSec = if ($env:POWERGENAI_VERIFY_TIMEOUT_SEC -match '^\d+$') { [int]$env:POWERGENAI_VERIFY_TIMEOUT_SEC } else { 300 }
    }
    $psi = [System.Diagnostics.ProcessStartInfo]::new('pwsh')
    foreach ($a in @('-NoProfile', '-NonInteractive', '-Command', $Command)) { [void]$psi.ArgumentList.Add($a) }
    $psi.WorkingDirectory = $WorkingDir
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::new()
    $p.StartInfo = $psi
    $timedOut = $false; $exit = -1; $out = ''; $err = ''
    try {
        [void]$p.Start()
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            $timedOut = $true
            try { $p.Kill($true) } catch { }
            try { [void]$p.WaitForExit(5000) } catch { }
        }
        try { $out = $outTask.GetAwaiter().GetResult() } catch { }
        try { $err = $errTask.GetAwaiter().GetResult() } catch { }
        if (-not $timedOut) { try { $exit = $p.ExitCode } catch { $exit = -1 } }
    } catch {
        return @{ Passed = $false; ExitCode = -1; Output = ('failed to start verify command: ' + $_.Exception.Message); TimedOut = $false }
    } finally {
        try { $p.Dispose() } catch { }
    }
    @{ Passed = (($exit -eq 0) -and (-not $timedOut)); ExitCode = [int]$exit; Output = ([string]$out + [string]$err); TimedOut = $timedOut }
}
```

- [ ] **Step 4: Run it, verify it passes** (4/4). The timeout test takes ~1s.

- [ ] **Step 5: Commit**

```powershell
git add Private/Invoke-GenAIVerifyCommand.ps1 tests/Private.VerifyCommand.Tests.ps1
git commit -m "feat(task): Invoke-GenAIVerifyCommand - isolated child-pwsh verify runner"
```

---

## Task 4: `Build-GenAIVerifyFixInstruction` + `Invoke-GenAIApplyFromInstruction`

**Files:** Create `Private/Build-GenAIVerifyFixInstruction.ps1`, `Private/Invoke-GenAIApplyFromInstruction.ps1`. Tests: `tests/Private.VerifyFixInstruction.Tests.ps1`, `tests/Private.ApplyFromInstruction.Tests.ps1`.

**Interfaces:**
- `Build-GenAIVerifyFixInstruction -Goal -StepDescription -VerifyCommand -VerifyOutput` → instruction string (pure).
- `Invoke-GenAIApplyFromInstruction -Instruction -WorkingDir -Model [-PromptLabel]` → an outcome hashtable:
  `@{ Outcome='applied'; Written=@() }` / `@{ Outcome='skip' }` / `@{ Outcome='decline' }` /
  `@{ Outcome='nochanges' }` / `@{ Outcome='gatefail'; Errors=@() }` / `@{ Outcome='error'; Message='' }`.
  Runs the SP3 pipeline (context → messages → `Invoke-GenAIBuildCall` → parse → critique → PS-gate → diff →
  not-a-repo warning → `y`/`s`/`N` → `Write-GenAIApplyChangeSet`). Executes no code.

- [ ] **Step 1: Write the failing tests**

Create `tests/Private.VerifyFixInstruction.Tests.ps1`:
```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Build-GenAIVerifyFixInstruction' {
    It 'includes the goal, step, command, and failure output' {
        InModuleScope PowerGenAI {
            $s = Build-GenAIVerifyFixInstruction -Goal 'ship it' -StepDescription 'add foo' -VerifyCommand './build.ps1 -Task Test' -VerifyOutput 'Assert failed at line 9'
            $s | Should -Match 'ship it'
            $s | Should -Match 'add foo'
            $s | Should -Match ([regex]::Escape('./build.ps1 -Task Test'))
            $s | Should -Match 'Assert failed at line 9'
        }
    }
}
```

Create `tests/Private.ApplyFromInstruction.Tests.ps1`:
```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAIApplyFromInstruction' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAITuiState = $null
            Mock Write-Host { }
            Mock Get-GenAIApplyContext { @{ TreePaths = @('a.ps1'); Files = @() } }
            Mock Build-GenAIApplyMessages { @(@{ role = 'user'; content = 'x' }) }
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"a.ps1","content":"# hi"}]}' }
            Mock ConvertFrom-GenAIApplyResponse { @([pscustomobject]@{ Path = 'a.ps1'; Content = '# hi' }) }
            Mock Get-GenAIApplyCritique { '' }
            Mock Test-GenAIApplyPowerShell { @{ Ok = $true; Errors = @() } }
            Mock Get-GenAIGitDiffLine { @('+ # hi') }
            Mock Format-GenAIGitDiffLine { @([pscustomobject]@{ Text = '+ # hi'; Color = 'Green' }) }
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Write-GenAIApplyChangeSet { @('a.ps1') }
        }
    }
    It 'returns applied and writes on y' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            $r = Invoke-GenAIApplyFromInstruction -Instruction 'do it' -WorkingDir $TestDrive -Model 'm'
            $r.Outcome | Should -Be 'applied'; $r.Written | Should -Contain 'a.ps1'
            Should -Invoke Write-GenAIApplyChangeSet -Times 1
        }
    }
    It 'returns skip on s and writes nothing' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 's' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'skip'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'returns decline on N' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'decline'
        }
    }
    It 'returns error when generation throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'boom' }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'error'
        }
    }
    It 'returns gatefail on a PS syntax error' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIApplyPowerShell { @{ Ok = $false; Errors = @('bad') } }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'gatefail'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'returns nochanges when the model produces no files' {
        InModuleScope PowerGenAI {
            Mock ConvertFrom-GenAIApplyResponse { @() }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'nochanges'
        }
    }
}
```

- [ ] **Step 2: Run both, verify they fail** — `CommandNotFoundException`.

- [ ] **Step 3: Implement `Private/Build-GenAIVerifyFixInstruction.ps1`:**

```powershell
function Build-GenAIVerifyFixInstruction {
    <#
    .SYNOPSIS
        Composes the instruction that asks the model to fix code so the verify command passes (pure).
    .DESCRIPTION
        Pure string builder. Combines the task goal, the step just applied, the human-fixed verify command,
        and its (already truncated + redacted) failure output. The model is asked for FILE CHANGES only -
        it never authors or runs a command.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Goal,
        [Parameter(Mandatory = $true)][string]$StepDescription,
        [Parameter(Mandatory = $true)][string]$VerifyCommand,
        [Parameter(Mandatory = $true)][string]$VerifyOutput
    )
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('Overall task goal: ' + $Goal)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('You just applied this step: ' + $StepDescription)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('The verify command `' + $VerifyCommand + '` FAILED with this output:')
    [void]$sb.AppendLine($VerifyOutput)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Fix the code so the verify command passes. Return ONLY the file changes; do not run or propose any command.')
    return $sb.ToString()
}
```

- [ ] **Step 4: Implement `Private/Invoke-GenAIApplyFromInstruction.ps1`:**

```powershell
function Invoke-GenAIApplyFromInstruction {
    <#
    .SYNOPSIS
        Runs the gated generate -> validate -> diff -> human-approved-write pipeline for one instruction.
    .DESCRIPTION
        Reuses the /apply helpers against an arbitrary WorkingDir/Model. Returns an outcome hashtable
        (applied/skip/decline/nochanges/gatefail/error). Writes files ONLY on the human 'y'; executes no
        code. Used by the SP4 verify fix loop (and is the shared apply core the SP3 step runner could later
        adopt).
    .NOTES
        PowerShell 7.6+. Lives in Private. No code execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes human-gated file changes; executes no code.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Instruction,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [Parameter(Mandatory = $true)][string]$Model,
        [string]$PromptLabel = 'Apply'
    )
    $spinner = $null; $spinRow = 0
    if ($script:genAITuiState) { $spinRow = [int]$script:genAITuiState.Height - 1; $spinner = Start-GenAISpinner -Row $spinRow -Col 3 }
    $changes = $null
    try {
        $ctx = Get-GenAIApplyContext -WorkingDir $WorkingDir -Instruction $Instruction
        $messages = Build-GenAIApplyMessages -Instruction $Instruction -Context $ctx
        $resp = Invoke-GenAIBuildCall -Messages $messages -Model $Model -Temperature 0.2 -MaxTokens 4000
        $changes = @(ConvertFrom-GenAIApplyResponse -Text ([string]$resp))
    } catch {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }
        return @{ Outcome = 'error'; Message = $_.Exception.Message }
    }
    if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }
    if ($changes.Count -eq 0) { return @{ Outcome = 'nochanges' } }

    $crit = Get-GenAIApplyCritique -Changes $changes
    if ($crit) { Write-Host "`nCritique:" -ForegroundColor Cyan; Write-Host $crit -ForegroundColor Gray }

    $gateFail = [System.Collections.Generic.List[string]]::new()
    foreach ($c in $changes) {
        $g = Test-GenAIApplyPowerShell -Path $c.Path -Content $c.Content
        if (-not $g.Ok) { $gateFail.Add("$($c.Path): $(@($g.Errors) -join '; ')") }
    }
    if ($gateFail.Count -gt 0) { return @{ Outcome = 'gatefail'; Errors = @($gateFail) } }

    foreach ($c in $changes) {
        $abs = Join-Path $WorkingDir ($c.Path -replace '/', '\')
        $oldLines = if (Test-Path -LiteralPath $abs) { ([System.IO.File]::ReadAllText($abs) -replace "`r`n", "`n") -split "`n" } else { @() }
        $newLines = if ([string]::IsNullOrEmpty([string]$c.Content)) { @() } else { ([string]$c.Content -replace "`r`n", "`n") -split "`n" }
        Write-Host ("`n--- " + $c.Path) -ForegroundColor Cyan
        foreach ($ln in (Format-GenAIGitDiffLine -DiffText ((Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"))) {
            Write-Host $ln.Text -ForegroundColor $ln.Color
        }
    }
    if (-not (Test-GenAIGitRepo -RepoPath $WorkingDir).IsRepo) { Write-Host "`n• Note: the working dir is not a git repo - applying has no automatic undo." -ForegroundColor DarkYellow }

    $ans = (Read-GenAIPrompt -Prompt ($PromptLabel + ' ' + $changes.Count + ' file change(s)? (y apply / s skip / N stop)')).Trim().ToLower()
    if ($ans -in @('y', 'yes')) {
        $written = @(Write-GenAIApplyChangeSet -WorkingDir $WorkingDir -Changes $changes)
        return @{ Outcome = 'applied'; Written = @($written) }
    } elseif ($ans -eq 's') {
        return @{ Outcome = 'skip' }
    } else {
        return @{ Outcome = 'decline' }
    }
}
```

- [ ] **Step 5: Run both test files, verify they pass** (1/1 + 6/6).

- [ ] **Step 6: Commit**

```powershell
git add Private/Build-GenAIVerifyFixInstruction.ps1 Private/Invoke-GenAIApplyFromInstruction.ps1 tests/Private.VerifyFixInstruction.Tests.ps1 tests/Private.ApplyFromInstruction.Tests.ps1
git commit -m "feat(task): verify fix-instruction builder + shared gated apply-from-instruction helper"
```

---

## Task 5: `Invoke-GenAITaskVerify` (gate + confirm + verify + capped fix loop)

**Files:** Modify `Public/Set-GenAITask.ps1` (add the function). Test: `tests/Public.TaskVerify.Tests.ps1`.

**Interfaces:** `Invoke-GenAITaskVerify [-Step <hashtable>]` → `[bool]` (verify ultimately passed). Uses
`Test-GenAIVerifyGate`, the per-session `$script:genAIVerifyConfirmed`, `Invoke-GenAIVerifyCommand`,
`Protect-GenAISensitiveText`, `Build-GenAIVerifyFixInstruction`, `Invoke-GenAIApplyFromInstruction`, and (when
`-Step` is given, on exhaustion/stop) `Set-GenAITaskStepOutcome`. Shared by `/task verify` and the `/task run`
post-apply hook.

- [ ] **Step 1: Write the failing tests** — create `tests/Public.TaskVerify.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAITaskVerify' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:taskRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAITaskPath { $script:taskRoot }
            Mock Write-Host { }
            $script:genAIActiveModel = 'test-model'
            $script:genAITuiState = $null
            $script:genAIVerifyConfirmed = $true            # skip the session confirm unless a test overrides
            $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY
            $script:savedMax = $env:POWERGENAI_VERIFY_MAX_ROUNDS
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            $rec = New-GenAITaskRecord -Name 'v1' -Goal 'g' -WorkingDir $TestDrive -VerifyCommand './build.ps1 -Task Test' -VerifyEnabled $true -Now '2026-07-02T09:00:00'
            $rec.Status = 'active'
            $rec.Steps = @(@{ Index = 0; Description = 'first'; Status = 'done'; Result = '' })
            Save-GenAITask -Root $script:taskRoot -Task $rec
            $script:genAITaskActive = $rec
            Mock Protect-GenAISensitiveText { param($Text) $Text }
        }
    }
    AfterEach { InModuleScope PowerGenAI { $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag; $env:POWERGENAI_VERIFY_MAX_ROUNDS = $script:savedMax } }

    It 'returns true and audits verify-pass when verify passes' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = 'ok'; TimedOut = $false } }
            Invoke-GenAITaskVerify | Should -BeTrue
            $audit = Join-Path (Join-Path $script:taskRoot (ConvertTo-GenAITaskSafeName -Name 'v1')) 'task-audit.jsonl'
            (Get-Content -LiteralPath $audit -Raw) | Should -Match 'verify-pass'
        }
    }
    It 'fixes then passes: applies a fix and re-verifies to green' {
        InModuleScope PowerGenAI {
            $script:vq = [System.Collections.Queue]::new()
            $script:vq.Enqueue(@{ Passed = $false; ExitCode = 1; Output = 'fail'; TimedOut = $false })
            $script:vq.Enqueue(@{ Passed = $true;  ExitCode = 0; Output = 'ok';   TimedOut = $false })
            Mock Invoke-GenAIVerifyCommand { $script:vq.Dequeue() }
            Mock Invoke-GenAIApplyFromInstruction { @{ Outcome = 'applied'; Written = @('a.ps1') } }
            Invoke-GenAITaskVerify -Step @{ Index = 0; Description = 'first'; Status = 'done'; Result = '' } | Should -BeTrue
            Should -Invoke Invoke-GenAIApplyFromInstruction -Times 1
        }
    }
    It 'exhausts the cap: marks the step failed and audits verify-exhausted' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_VERIFY_MAX_ROUNDS = '2'
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $false; ExitCode = 1; Output = 'still failing'; TimedOut = $false } }
            Mock Invoke-GenAIApplyFromInstruction { @{ Outcome = 'applied'; Written = @('a.ps1') } }
            Invoke-GenAITaskVerify -Step @{ Index = 0; Description = 'first'; Status = 'done'; Result = '' } | Should -BeFalse
            (Import-GenAITask -Name 'v1' -Root $script:taskRoot).Steps[0].Status | Should -Be 'failed'
            $audit = Join-Path (Join-Path $script:taskRoot (ConvertTo-GenAITaskSafeName -Name 'v1')) 'task-audit.jsonl'
            (Get-Content -LiteralPath $audit -Raw) | Should -Match 'verify-exhausted'
        }
    }
    It 'stops the loop when you decline a fix' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $false; ExitCode = 1; Output = 'fail'; TimedOut = $false } }
            Mock Invoke-GenAIApplyFromInstruction { @{ Outcome = 'decline' } }
            Invoke-GenAITaskVerify -Step @{ Index = 0; Description = 'first'; Status = 'done'; Result = '' } | Should -BeFalse
            Should -Invoke Invoke-GenAIVerifyCommand -Times 1
        }
    }
    It 'does not run when the gate is closed (task not enabled)' {
        InModuleScope PowerGenAI {
            $t = Import-GenAITask -Name 'v1' -Root $script:taskRoot; $t.VerifyEnabled = $false; $script:genAITaskActive = $t
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = ''; TimedOut = $false } }
            Invoke-GenAITaskVerify | Should -BeFalse
            Should -Invoke Invoke-GenAIVerifyCommand -Times 0
        }
    }
    It 'does not run when the session confirm is declined' {
        InModuleScope PowerGenAI {
            $script:genAIVerifyConfirmed = $false
            Mock Read-GenAIPrompt { 'no' }
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = ''; TimedOut = $false } }
            Invoke-GenAITaskVerify | Should -BeFalse
            Should -Invoke Invoke-GenAIVerifyCommand -Times 0
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails** — `Invoke-GenAITaskVerify` not defined.

- [ ] **Step 3: Implement** — add `Invoke-GenAITaskVerify` to `Public/Set-GenAITask.ps1` (after `Invoke-GenAITaskStep`/`Set-GenAITaskStepOutcome`, before the `Register-GenAISlashCommand` call):

```powershell
function Invoke-GenAITaskVerify {
    <#
    .SYNOPSIS
        Runs the active task's human-fixed VerifyCommand and, on failure, drives a capped gated fix loop.
    .DESCRIPTION
        The APPROVED-EXECUTION action. Only runs when Test-GenAIVerifyGate allows (env flag + per-task
        VerifyEnabled + non-empty command) AND a per-session typed 'run' confirmation is given. Runs the
        command via Invoke-GenAIVerifyCommand (isolated child pwsh); on PASS audits verify-pass and returns
        $true. On FAIL, up to POWERGENAI_VERIFY_MAX_ROUNDS (default 3) rounds: build a fix instruction from
        the redacted+truncated output -> Invoke-GenAIApplyFromInstruction (gated write) -> re-verify. Stops
        on pass, cap, or a non-applied round; on stop/exhaust marks -Step failed (if given). The AI never
        authors or runs a command; the VerifyCommand is the only thing executed.
    .PARAMETER Step
        The step just applied (from /task run); marked failed on exhaustion/stop. Omitted for standalone /task verify.
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Executes ONLY the human-fixed VerifyCommand.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Runs the human-fixed verify command (flagged/gated/audited) and persists task state; no AI/model output is executed.')]
    [CmdletBinding()]
    param([hashtable]$Step)
    $active = $script:genAITaskActive
    if (-not $active) { Write-Host "`n• No active task.`n" -ForegroundColor Yellow; return $false }

    $gate = Test-GenAIVerifyGate -Task $active
    if (-not $gate.Allowed) {
        $why = switch ($gate.Reason) {
            'env'   { 'verify execution is OFF ($env:POWERGENAI_ENABLE_VERIFY is not set)' }
            'task'  { "this task is not verify-enabled (use /task verify enable)" }
            'nocmd' { 'this task has no verify command' }
            default { 'verify is not available' }
        }
        Write-Host ("`n• Cannot run verify: " + $why + ".`n") -ForegroundColor Yellow
        return $false
    }

    if (-not $script:genAIVerifyConfirmed) {
        Write-Host ("`n⚠ Execution is enabled for task '" + [string]$active.Name + "'.") -ForegroundColor Yellow
        Write-Host ('  Verify command: ' + [string]$active.VerifyCommand) -ForegroundColor Gray
        $c = (Read-GenAIPrompt -Prompt ("This RUNS a real command in " + [string]$active.WorkingDir + ". Type 'run' to confirm")).Trim()
        if ($c -ne 'run') { Write-Host "`n• Verify not confirmed; nothing was run.`n" -ForegroundColor DarkGray; return $false }
        $script:genAIVerifyConfirmed = $true
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-confirmed'; user = $env:USERNAME }
    }

    $max = if ($env:POWERGENAI_VERIFY_MAX_ROUNDS -match '^\d+$') { [int]$env:POWERGENAI_VERIFY_MAX_ROUNDS } else { 3 }
    $model = if ([string]$active.Model) { [string]$active.Model } elseif ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    $work = [string]$active.WorkingDir

    $res = Invoke-GenAIVerifyCommand -Command ([string]$active.VerifyCommand) -WorkingDir $work
    $redacted = [string](Protect-GenAISensitiveText -Text ([string]$res.Output))
    Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-run'; user = $env:USERNAME; command = [string]$active.VerifyCommand; exitCode = [int]$res.ExitCode; passed = [bool]$res.Passed; timedOut = [bool]$res.TimedOut }
    $tail = ((($redacted -split "`n") | Select-Object -Last 30) -join "`n")
    if ($tail.Trim()) { Write-Host "`n--- verify output (tail) ---" -ForegroundColor DarkGray; Write-Host $tail -ForegroundColor Gray }

    if ($res.Passed) {
        Write-Host "`n• Verify PASSED.`n" -ForegroundColor Green
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-pass'; user = $env:USERNAME }
        return $true
    }
    Write-Host ("`n• Verify FAILED (exit " + [int]$res.ExitCode + $(if ($res.TimedOut) { ', timed out' } else { '' }) + ").") -ForegroundColor Red

    $round = 0
    while ($round -lt $max) {
        $round++
        $out = $redacted
        $lines = $out -split "`n"; if ($lines.Count -gt 200) { $out = (($lines[-200..-1]) -join "`n") }
        if ($out.Length -gt 8000) { $out = $out.Substring($out.Length - 8000) }
        $stepDesc = if ($Step) { [string]$Step.Description } else { 'the most recent change' }
        $instruction = Build-GenAIVerifyFixInstruction -Goal ([string]$active.Goal) -StepDescription $stepDesc -VerifyCommand ([string]$active.VerifyCommand) -VerifyOutput $out
        Write-Host ("`n• Drafting a fix (round " + $round + ' of ' + $max + ')...') -ForegroundColor Cyan
        $r = Invoke-GenAIApplyFromInstruction -Instruction $instruction -WorkingDir $work -Model $model -PromptLabel ('Apply fix (round ' + $round + '/' + $max + ') -')
        if ([string]$r.Outcome -ne 'applied') {
            Write-Host ("`n• Fix not applied (" + [string]$r.Outcome + "); stopping the verify loop.`n") -ForegroundColor DarkGray
            break
        }
        $res = Invoke-GenAIVerifyCommand -Command ([string]$active.VerifyCommand) -WorkingDir $work
        $redacted = [string](Protect-GenAISensitiveText -Text ([string]$res.Output))
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-run'; user = $env:USERNAME; command = [string]$active.VerifyCommand; exitCode = [int]$res.ExitCode; passed = [bool]$res.Passed; timedOut = [bool]$res.TimedOut }
        if ($res.Passed) {
            Write-Host "`n• Verify PASSED after the fix.`n" -ForegroundColor Green
            Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-pass'; user = $env:USERNAME }
            return $true
        }
        Write-Host ("`n• Verify still FAILED (exit " + [int]$res.ExitCode + ").") -ForegroundColor Red
    }

    if ($Step) {
        Set-GenAITaskStepOutcome -Active $script:genAITaskActive -Index ([int]$Step.Index) -Status 'failed' -Result ('verify failing: exit ' + [int]$res.ExitCode) -AuditEvent 'verify-exhausted' -AuditExtra @{ exitCode = [int]$res.ExitCode }
    } else {
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-exhausted'; user = $env:USERNAME; exitCode = [int]$res.ExitCode }
    }
    Write-Host ("`n• Verify did not pass. The step is marked failed - review, then /task run to retry.`n") -ForegroundColor Yellow
    return $false
}
```

- [ ] **Step 4: Run it, verify it passes** (7/7).

- [ ] **Step 5: Commit**

```powershell
git add Public/Set-GenAITask.ps1 tests/Public.TaskVerify.Tests.ps1
git commit -m "feat(task): Invoke-GenAITaskVerify - gated verify runner + capped auto-iterate loop"
```

---

## Task 6: Wiring, startup notice, docs, governance grep, full suite/lint

**Files:** Modify `Public/Set-GenAITask.ps1` (dispatcher `verify` case; `/task new` prompt; `/task run` hook; help/usage/CBH), `Public/Start-GenAIChat.ps1` (notice), `CLAUDE.md`. Test: extend `tests/Public.TaskDispatch.Tests.ps1`.

- [ ] **Step 1: Write the failing tests** — add to `tests/Public.TaskDispatch.Tests.ps1` (inside the existing `Describe`):

```powershell
    It 'verify enable sets the task VerifyEnabled flag and persists it' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            Set-GenAITask -CommandInput 'verify enable'
            (Import-GenAITask -Name 'vtask' -Root $script:taskRoot).VerifyEnabled | Should -BeTrue
        }
    }
    It 'verify disable clears the flag' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            Set-GenAITask -CommandInput 'verify enable'
            Set-GenAITask -CommandInput 'verify disable'
            (Import-GenAITask -Name 'vtask' -Root $script:taskRoot).VerifyEnabled | Should -BeFalse
        }
    }
    It 'bare verify delegates to Invoke-GenAITaskVerify' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            Mock Invoke-GenAITaskVerify { $true }
            Set-GenAITask -CommandInput 'verify'
            Should -Invoke Invoke-GenAITaskVerify -Times 1
        }
    }
```

- [ ] **Step 2: Run it, verify it fails** — `verify` is an unknown subcommand.

- [ ] **Step 3: Add the `verify` dispatcher case** in `Set-GenAITask` (after the `'run'` case):

```powershell
        'run' { Invoke-GenAITaskStep; return }
        'verify' {
            $arg = ($rest.Trim()).ToLower()
            if ($arg -in @('enable', 'disable')) {
                if (-not $script:genAITaskActive) { Write-Host "`n• No active task.`n" -ForegroundColor Yellow; return }
                $now = (Get-Date).ToString('o')
                $val = ($arg -eq 'enable')
                $snap = Set-GenAITaskState -Task $script:genAITaskActive -Now $now
                $snap.VerifyEnabled = $val
                $script:genAITaskActive = $snap
                Save-GenAITask -Task $snap
                Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = $(if ($val) { 'verify-enabled' } else { 'verify-disabled' }); user = $env:USERNAME }
                Write-Host ("`n• Verify execution " + $(if ($val) { 'ENABLED' } else { 'disabled' }) + " for task '" + [string]$snap.Name + "'" + $(if ($val) { ' (still needs $env:POWERGENAI_ENABLE_VERIFY + a per-session confirm)' } else { '' }) + ".`n") -ForegroundColor $(if ($val) { 'Yellow' } else { 'DarkGray' })
                return
            }
            [void](Invoke-GenAITaskVerify); return
        }
```

- [ ] **Step 4: Prompt for `VerifyEnabled` in `/task new`** (only when a verify command was given). In the `'new'` case, after `$verify = (Read-GenAIPrompt ...)` and before `$rec = New-GenAITaskRecord ...`, add:

```powershell
            $verifyEnabled = $false
            if (-not [string]::IsNullOrWhiteSpace($verify)) {
                $ve = (Read-GenAIPrompt -Prompt 'Allow running this verify command later (approved-execution, still gated)? (y/N)').Trim()
                $verifyEnabled = ($ve -match '^(y|yes)$')
            }
```
and pass `-VerifyEnabled $verifyEnabled` on the `New-GenAITaskRecord` call.

- [ ] **Step 5: Hook verify into `/task run`** — in `Invoke-GenAITaskStep`'s `y` branch, replace:

```powershell
            Write-Host "`n• Next: /task run  (or /task show to review).`n" -ForegroundColor DarkGray
```
with:
```powershell
            if ((Test-GenAIVerifyGate -Task $script:genAITaskActive).Allowed) { [void](Invoke-GenAITaskVerify -Step $step) }
            Write-Host "`n• Next: /task run  (or /task show to review).`n" -ForegroundColor DarkGray
```
(This runs verify only when all three gates would pass; otherwise `/task run` is byte-identical to SP3. The call is inside the existing `try`, so a verify-path throw is still caught as `step-error`.)

- [ ] **Step 6: Update help/usage/CBH/-Description** — add `verify` to: the CBH `.DESCRIPTION` subcommand list; the list-footer `Write-Host`; the `default` case usage; and the `Register-GenAISlashCommand -Description`. Example for the footer: `... | run | verify | switch <name> | ...`.

- [ ] **Step 7: Startup notice** in `Public/Start-GenAIChat.ps1` — after the banner is shown (near the other startup notices), add:

```powershell
    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_ENABLE_VERIFY) -and $env:POWERGENAI_ENABLE_VERIFY -notin @('0','false','no','off')) {
        Write-Host "`n[!] verify execution ENABLED (POWERGENAI_ENABLE_VERIFY) - per-task opt-in + a per-session confirm are still required." -ForegroundColor Yellow
    }
```
(Place it where other `$env:POWERGENAI_*` startup branches live; match the surrounding style. Use plain ASCII `[!]` to avoid banner encoding concerns.)

- [ ] **Step 8: CLAUDE.md note** — in the Tasks bullet, after the `/task run` sentence, append:

```
`/task verify` (sub-project 4, **approved auto-verify**) RUNS the human-fixed `VerifyCommand` in an isolated child pwsh — the first executing capability — behind three gates (`$POWERGENAI_ENABLE_VERIFY` off-by-default + per-task `VerifyEnabled` via `/task verify enable` + a per-session typed `run` confirm), fully audited; on failure it drives a capped (default 3, `$POWERGENAI_VERIFY_MAX_ROUNDS`) gated auto-iterate loop (AI drafts a code fix from the redacted failure output → your `y` → re-verify). `/task run` runs verify automatically after a step apply when enabled. The AI never authors or runs the command; only `$task.VerifyCommand` is ever executed. Ships to IL5 with the flag unset.
```

- [ ] **Step 9: Run the dispatcher + verify tests, then the governance grep**

Run `tests/Public.TaskDispatch.Tests.ps1` (expect all pass incl. the 3 new) and `tests/Public.TaskVerify.Tests.ps1` (7/7).
Governance grep:
```powershell
pwsh -NoProfile -Command "Select-String -Path ./Public/Set-GenAITask.ps1,./Private/Invoke-GenAIVerifyCommand.ps1,./Private/Invoke-GenAIApplyFromInstruction.ps1 -Pattern 'Invoke-Expression','\biex\b','Invoke-Command','\.Invoke\('"
```
Expected: the ONLY execution is inside `Invoke-GenAIVerifyCommand` (the child-pwsh spawn) and it is fed only `$active.VerifyCommand`. Confirm no `Invoke-Expression`/`iex`/`Invoke-Command` on any model output, and that `Invoke-GenAIVerifyCommand` is called only with `[string]$active.VerifyCommand` (grep `Invoke-GenAIVerifyCommand -Command` → only `$active.VerifyCommand`).

- [ ] **Step 10: Full suite + lint**

`./build.ps1 -Task Test` (0 failed; record count) and `./build.ps1 -Task Lint` (0 Error-severity).

- [ ] **Step 11: Commit**

```powershell
git add Public/Set-GenAITask.ps1 Public/Start-GenAIChat.ps1 CLAUDE.md tests/Public.TaskDispatch.Tests.ps1
git commit -m "feat(task): wire /task verify + /task run auto-verify, startup notice, docs"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** 3-gate enablement → Task 2 (`Test-GenAIVerifyGate` env+task) + Task 5 (session confirm) + Task 6 (startup notice, `/task new` prompt, `verify enable|disable`); isolated child-pwsh execution → Task 3; capped fix loop → Task 5 (`$max`, per-round gated apply via Task 4's helper, re-verify, exhaustion→step failed); trigger auto-after-step + standalone → Task 6 (`/task run` hook + `verify` case); redaction/truncation → Task 5 (`Protect-GenAISensitiveText` + last 200 lines/8 KB); `VerifyEnabled` data → Task 1; audit events → Tasks 5/6; governance no-non-verify-execution → Task 6 grep; docs → Task 6.

**Placeholder scan:** none — every code and test block is complete; every command has an expected result.

**Type consistency:** `Test-GenAIVerifyGate -Task` → `@{Allowed;Reason}`; `Invoke-GenAIVerifyCommand -Command -WorkingDir -TimeoutSec` → `@{Passed;ExitCode;Output;TimedOut}`; `Build-GenAIVerifyFixInstruction -Goal -StepDescription -VerifyCommand -VerifyOutput` → string; `Invoke-GenAIApplyFromInstruction -Instruction -WorkingDir -Model -PromptLabel` → `@{Outcome;…}`; `Invoke-GenAITaskVerify [-Step]` → bool; `VerifyEnabled` bool threaded through create/import/state; reused `/apply`/git/task-store signatures match SP3. `Set-GenAITaskStepOutcome` (SP3) used with `-AuditEvent 'verify-exhausted'`.

**Governance:** the single execution sink is `Invoke-GenAIVerifyCommand`, called only with `$active.VerifyCommand`, only past `Test-GenAIVerifyGate` + the session confirm; AI output flows through `Invoke-GenAIApplyFromInstruction` as gated file writes, never executed. Off by default; visible when on; audited.

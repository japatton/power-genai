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
            $script:genAIVerifyConfirmedTasks = @{ 'v1' = $true }   # per-task confirm: pre-confirm v1 unless a test overrides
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
            Invoke-GenAITaskVerify | Should -Be 'pass'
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
            Invoke-GenAITaskVerify -Step @{ Index = 0; Description = 'first'; Status = 'done'; Result = '' } | Should -Be 'pass'
            Should -Invoke Invoke-GenAIApplyFromInstruction -Times 1
        }
    }
    It 'exhausts the cap: marks the step failed and audits verify-exhausted' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_VERIFY_MAX_ROUNDS = '2'
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $false; ExitCode = 1; Output = 'still failing'; TimedOut = $false } }
            Mock Invoke-GenAIApplyFromInstruction { @{ Outcome = 'applied'; Written = @('a.ps1') } }
            Invoke-GenAITaskVerify -Step @{ Index = 0; Description = 'first'; Status = 'done'; Result = '' } | Should -Be 'fail'
            $t2 = Import-GenAITask -Name 'v1' -Root $script:taskRoot
            $t2.Steps[0].Status | Should -Be 'failed'
            $t2.Steps[0].Result | Should -Match 'still failing'
            $audit = Join-Path (Join-Path $script:taskRoot (ConvertTo-GenAITaskSafeName -Name 'v1')) 'task-audit.jsonl'
            (Get-Content -LiteralPath $audit -Raw) | Should -Match 'verify-exhausted'
        }
    }
    It 'stops the loop when you decline a fix' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $false; ExitCode = 1; Output = 'fail'; TimedOut = $false } }
            Mock Invoke-GenAIApplyFromInstruction { @{ Outcome = 'decline' } }
            Invoke-GenAITaskVerify -Step @{ Index = 0; Description = 'first'; Status = 'done'; Result = '' } | Should -Be 'fail'
            Should -Invoke Invoke-GenAIVerifyCommand -Times 1 -Exactly
        }
    }
    It 'does not run when the working dir no longer exists' {
        InModuleScope PowerGenAI {
            $t = Import-GenAITask -Name 'v1' -Root $script:taskRoot
            $t.WorkingDir = Join-Path $TestDrive ('gone-' + [Guid]::NewGuid().ToString('N'))
            $script:genAITaskActive = $t
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = ''; TimedOut = $false } }
            Invoke-GenAITaskVerify | Should -Be 'blocked'
            Should -Invoke Invoke-GenAIVerifyCommand -Times 0 -Exactly
        }
    }
    It 'does not run when the gate is closed (task not enabled)' {
        InModuleScope PowerGenAI {
            $t = Import-GenAITask -Name 'v1' -Root $script:taskRoot; $t.VerifyEnabled = $false; $script:genAITaskActive = $t
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = ''; TimedOut = $false } }
            Invoke-GenAITaskVerify | Should -Be 'blocked'
            Should -Invoke Invoke-GenAIVerifyCommand -Times 0 -Exactly
        }
    }
    It 'does not run when the typed confirm is declined' {
        InModuleScope PowerGenAI {
            $script:genAIVerifyConfirmedTasks = @{}   # v1 not yet confirmed -> the prompt fires
            Mock Read-GenAIPrompt { 'no' }
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = ''; TimedOut = $false } }
            Invoke-GenAITaskVerify | Should -Be 'declined'
            Should -Invoke Invoke-GenAIVerifyCommand -Times 0 -Exactly
        }
    }
    It 'the typed verify confirm applies per task, not per session (A6c)' {
        InModuleScope PowerGenAI {
            $script:genAIVerifyConfirmedTasks = @{}   # start with no task confirmed
            $rec2 = New-GenAITaskRecord -Name 'v2' -Goal 'g2' -WorkingDir $TestDrive -VerifyCommand './build.ps1 -Task Test' -VerifyEnabled $true -Now '2026-07-02T10:00:00'
            $rec2.Status = 'active'
            $rec2.Steps = @(@{ Index = 0; Description = 'first'; Status = 'done'; Result = '' })
            Save-GenAITask -Root $script:taskRoot -Task $rec2

            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = 'ok'; TimedOut = $false } }
            $script:confirmPrompts = 0
            Mock Read-GenAIPrompt { $script:confirmPrompts++; 'run' }

            # Task A (v1) confirms once
            $script:genAITaskActive = Import-GenAITask -Name 'v1' -Root $script:taskRoot
            Invoke-GenAITaskVerify | Should -Be 'pass'
            $script:confirmPrompts | Should -Be 1

            # Task B (v2) must STILL prompt - the confirm is per-task, not per-session
            $script:genAITaskActive = Import-GenAITask -Name 'v2' -Root $script:taskRoot
            Invoke-GenAITaskVerify | Should -Be 'pass'
            $script:confirmPrompts | Should -Be 2

            # Re-running task A does NOT re-prompt (already confirmed)
            $script:genAITaskActive = Import-GenAITask -Name 'v1' -Root $script:taskRoot
            Invoke-GenAITaskVerify | Should -Be 'pass'
            $script:confirmPrompts | Should -Be 2
        }
    }
    It '/task verify run refuses on a terminal (abandoned) task (A3)' {
        InModuleScope PowerGenAI {
            $t = Import-GenAITask -Name 'v1' -Root $script:taskRoot
            $t.Status = 'abandoned'
            $script:genAITaskActive = $t
            Mock Invoke-GenAIVerifyCommand { @{ Passed = $true; ExitCode = 0; Output = ''; TimedOut = $false } }
            Invoke-GenAITaskVerify | Should -Be 'blocked'
            Should -Invoke Invoke-GenAIVerifyCommand -Times 0 -Exactly
        }
    }
}

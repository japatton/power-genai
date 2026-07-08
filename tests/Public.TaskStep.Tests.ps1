BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITask /task run (Invoke-GenAITaskStep)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:taskRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAITaskPath { $script:taskRoot }
            Mock Write-Host { }
            $script:genAIActiveModel = 'test-model'
            $script:genAITuiState = $null
            # A task with two pending steps, working dir = TestDrive (exists)
            $rec = New-GenAITaskRecord -Name 'run1' -Goal 'do things' -WorkingDir $TestDrive -Now '2026-07-02T09:00:00'
            $rec.Status = 'active'
            $rec.Steps = @(
                @{ Index = 0; Description = 'first step'; Status = 'pending'; Result = '' }
                @{ Index = 1; Description = 'second step'; Status = 'pending'; Result = '' }
            )
            Save-GenAITask -Root $script:taskRoot -Task $rec
            $script:genAITaskActive = $rec
            # Pipeline mocks (defaults: clean generate, syntax OK, not a git repo)
            Mock Get-GenAIApplyContext { @{ TreePaths = @('a.ps1'); Files = @() } }
            Mock Build-GenAIApplyMessages { @(@{ role = 'user'; content = 'x' }) }
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"a.ps1","content":"# hi"}]}' }
            Mock ConvertFrom-GenAIApplyResponse { @([pscustomobject]@{ Path = 'a.ps1'; Content = '# hi' }) }
            Mock Get-GenAIApplyCritique { '' }
            Mock Test-GenAIApplyPowerShell { @{ Ok = $true; Errors = @() } }
            Mock Get-GenAIGitDiffLine { @('+ # hi') }
            Mock Format-GenAIGitDiffLine { @([pscustomobject]@{ Text = '+ # hi'; Color = 'Green' }) }
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            Mock Write-GenAIApplyChangeSet { @('a.ps1') }
        }
    }
    It 'applies the next step, marks it done, persists and audits' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'done'
            ($t.Steps | Where-Object { $_.Index -eq 1 }).Status | Should -Be 'pending'
            $script:genAITaskActive.Steps[0].Status | Should -Be 'done'
            Should -Invoke Write-GenAIApplyChangeSet -Times 1
            $audit = Join-Path (Join-Path $script:taskRoot (ConvertTo-GenAITaskSafeName -Name 'run1')) 'task-audit.jsonl'
            (Get-Content -LiteralPath $audit -Raw) | Should -Match 'step-applied'
        }
    }
    It 'skips the step on s and moves nothing else' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 's' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'skipped'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'leaves the step pending on decline and writes nothing' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'pending'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'marks the step failed when generation throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'gateway down' }
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'failed'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'marks the step failed when the PowerShell syntax gate fails' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIApplyPowerShell { @{ Ok = $false; Errors = @('parse error at line 1') } }
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'failed'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'does not call the model when every step is done or skipped' {
        InModuleScope PowerGenAI {
            $rec = $script:genAITaskActive
            $rec.Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'done'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'skipped'; Result = '' }
            )
            Save-GenAITask -Root $script:taskRoot -Task $rec
            $script:genAITaskActive = $rec
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'run'
            Should -Invoke Invoke-GenAIBuildCall -Times 0
        }
    }
    It 'reports when there is no active task' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Set-GenAITask -CommandInput 'run'
            Should -Invoke Invoke-GenAIBuildCall -Times 0
        }
    }
    It 'commits the applied step when the working dir is a git repo' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Add-GenAIGitFile { }
            Mock New-GenAIGitCommit { 'abcdef1234567890' }
            $script:answers = [System.Collections.Queue]::new()
            $script:answers.Enqueue('y'); $script:answers.Enqueue('y')
            Mock Read-GenAIPrompt { $script:answers.Dequeue() }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'done'
            Should -Invoke Add-GenAIGitFile -Times 1
            Should -Invoke New-GenAIGitCommit -Times 1
        }
    }
    It 'audits step-error and keeps the step done when the commit throws after a successful write' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Add-GenAIGitFile { throw 'git index locked' }
            $script:answers = [System.Collections.Queue]::new()
            $script:answers.Enqueue('y'); $script:answers.Enqueue('y')
            Mock Read-GenAIPrompt { $script:answers.Dequeue() }
            Set-GenAITask -CommandInput 'run'
            $t = Import-GenAITask -Name 'run1' -Root $script:taskRoot
            ($t.Steps | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'done'
            $audit = Join-Path (Join-Path $script:taskRoot (ConvertTo-GenAITaskSafeName -Name 'run1')) 'task-audit.jsonl'
            (Get-Content -LiteralPath $audit -Raw) | Should -Match 'step-error'
        }
    }
    It 'returns the applied outcome on a gated apply' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAITaskStep) | Should -Be 'applied'
        }
    }
    It 'returns the skipped outcome on s' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 's' }
            (Invoke-GenAITaskStep) | Should -Be 'skipped'
        }
    }
    It 'returns the declined outcome on N' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            (Invoke-GenAITaskStep) | Should -Be 'declined'
        }
    }
    It 'returns the failed outcome on a PS-gate failure' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIApplyPowerShell { @{ Ok = $false; Errors = @('parse error') } }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAITaskStep) | Should -Be 'failed'
        }
    }
    It 'returns the failed outcome when the verify hook fails' {
        InModuleScope PowerGenAI {
            $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY
            try {
                $env:POWERGENAI_ENABLE_VERIFY = '1'
                $t = $script:genAITaskActive; $t.VerifyEnabled = $true; $t.VerifyCommand = './v.ps1'; $script:genAITaskActive = $t
                Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
                Mock Invoke-GenAITaskVerify { 'fail' }
                Mock Read-GenAIPrompt { 'y' }
                (Invoke-GenAITaskStep) | Should -Be 'failed'
            } finally { $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag }
        }
    }
    It 'returns the paused outcome when the verify confirm is declined' {
        InModuleScope PowerGenAI {
            $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY
            try {
                $env:POWERGENAI_ENABLE_VERIFY = '1'
                $t = $script:genAITaskActive; $t.VerifyEnabled = $true; $t.VerifyCommand = './v.ps1'; $script:genAITaskActive = $t
                Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
                Mock Invoke-GenAITaskVerify { 'declined' }
                Mock Read-GenAIPrompt { 'y' }
                (Invoke-GenAITaskStep) | Should -Be 'paused'
            } finally { $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag }
        }
    }
    It 'returns the none outcome when no step is actionable' {
        InModuleScope PowerGenAI {
            $t = $script:genAITaskActive
            $t.Steps = @(@{ Index = 0; Description = 'a'; Status = 'done'; Result = '' })
            $script:genAITaskActive = $t
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAITaskStep) | Should -Be 'none'
        }
    }
    It 'names the step number and description in the apply gate prompt' {
        InModuleScope PowerGenAI {
            $script:capturedPrompt = $null
            Mock Read-GenAIPrompt { $script:capturedPrompt = $Prompt; 'n' }
            Invoke-GenAITaskStep | Out-Null
            $script:capturedPrompt | Should -Match "for step 1 'first step'\?"
        }
    }
    It 'ellipsis-truncates a long step description in the apply gate prompt to 40 chars' {
        InModuleScope PowerGenAI {
            $long = 'x' * 60
            $t = $script:genAITaskActive
            $t.Steps = @(@{ Index = 0; Description = $long; Status = 'pending'; Result = '' })
            $script:genAITaskActive = $t
            $script:capturedPrompt = $null
            Mock Read-GenAIPrompt { $script:capturedPrompt = $Prompt; 'n' }
            Invoke-GenAITaskStep | Out-Null
            $expected = ('x' * 39) + [char]0x2026
            $script:capturedPrompt | Should -BeLike ("*'" + $expected + "'?*")
            $script:capturedPrompt | Should -Not -Match ('x{40}')
        }
    }
}

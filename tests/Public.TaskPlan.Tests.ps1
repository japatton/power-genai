BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITask plan' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:taskRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAITaskPath { $script:taskRoot }
            Mock Write-Host { }
            Mock Get-GenAIGitWorkingFile { @('Public/A.ps1', 'Public/B.ps1') }
            Mock Test-GenAIJsonModeSupport { $true }
            Mock Invoke-GenAIBuildCall { '{"steps":[{"description":"step one"},{"description":"step two"}]}' }
            $script:genAITuiState = $null
            $script:genAIActiveModel = 'test-model'
            $rec = New-GenAITaskRecord -Name 'plantask' -Goal 'add a /foo command' -WorkingDir $TestDrive -Now '2026-07-01T09:00:00'
            $rec.Status = 'active'
            $script:genAITaskActive = $rec
            Save-GenAITask -Task $rec -Root $script:taskRoot
        }
    }
    It 'writes the approved plan into the active task Steps and persists it' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'plan'
            @($script:genAITaskActive.Steps).Count | Should -Be 2
            $script:genAITaskActive.Steps[0].Index | Should -Be 0
            $script:genAITaskActive.Steps[0].Description | Should -Be 'step one'
            $script:genAITaskActive.Steps[0].Status | Should -Be 'pending'
            $saved = Import-GenAITask -Name 'plantask' -Root $script:taskRoot
            @($saved.Steps).Count | Should -Be 2
            $saved.Steps[1].Description | Should -Be 'step two'
            $script:genAITaskActive.Steps[1].Status | Should -Be 'pending'
            $auditLog = Join-Path (Join-Path $script:taskRoot 'plantask') 'task-audit.jsonl'
            (Get-Content -LiteralPath $auditLog -Raw) | Should -Match 'planned'
        }
    }
    It 'cancels without writing steps when not approved' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAITask -CommandInput 'plan'
            @($script:genAITaskActive.Steps).Count | Should -Be 0
        }
    }
    It 'does nothing when there is no active task' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'plan'
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
        }
    }
    It 'does nothing when the active task has no goal' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            $t = New-GenAITaskRecord -Name 'nogoal' -Goal 'placeholder' -WorkingDir $TestDrive -Now '2026-07-01T09:00:00'
            $t.Goal = ''
            $script:genAITaskActive = $t
            Set-GenAITask -CommandInput 'plan'
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
            @($script:genAITaskActive.Steps).Count | Should -Be 0
        }
    }
}

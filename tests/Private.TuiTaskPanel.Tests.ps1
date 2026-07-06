BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiTaskSnapshot' {
    AfterEach { InModuleScope PowerGenAI { $script:genAITaskActive = $null } }

    It 'returns $null when no task is active' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Get-GenAITuiTaskSnapshot | Should -BeNullOrEmpty
        }
    }
    It 'projects name/status/progress and 1-based step numbers' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 'refactor-auth'; Status = 'active'
                Steps = @(
                    @{ Index = 0; Description = 'add tests';   Status = 'done' }
                    @{ Index = 1; Description = 'wire config'; Status = 'active' }
                    @{ Index = 2; Description = 'update docs'; Status = 'pending' }
                    @{ Index = 3; Description = 'verify';      Status = 'skipped' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            $snap.Name | Should -Be 'refactor-auth'
            $snap.Status | Should -Be 'active'
            $snap.Total | Should -Be 4
            $snap.Done | Should -Be 2            # done + skipped
            $snap.Steps[0].Num | Should -Be 1
            $snap.Steps[1].Num | Should -Be 2
            $snap.Steps[1].Desc | Should -Be 'wire config'
            $snap.Steps[1].Status | Should -Be 'active'
        }
    }
}

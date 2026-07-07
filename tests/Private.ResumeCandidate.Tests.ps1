BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIResumeCandidateTask' {
    It 'picks the most-recently-used NON-terminal task, skipping a newer terminal one' {
        InModuleScope PowerGenAI {
            Mock Get-GenAITaskList {
                @(
                    @{ Name = 'newest-done'; Status = 'done';   LastUsed = '2026-07-01T09:00:00' }
                    @{ Name = 'recent';      Status = 'paused'; LastUsed = '2026-06-30T09:00:00' }
                    @{ Name = 'old';         Status = 'paused'; LastUsed = '2026-06-29T09:00:00' }
                )
            }
            (Get-GenAIResumeCandidateTask).Name | Should -Be 'recent'
        }
    }
    It 'returns $null when every task is terminal (done/abandoned)' {
        InModuleScope PowerGenAI {
            Mock Get-GenAITaskList {
                @(
                    @{ Name = 'a'; Status = 'done';      LastUsed = '2026-07-01T09:00:00' }
                    @{ Name = 'b'; Status = 'abandoned'; LastUsed = '2026-06-30T09:00:00' }
                )
            }
            Get-GenAIResumeCandidateTask | Should -BeNullOrEmpty
        }
    }
    It 'returns $null on an empty registry' {
        InModuleScope PowerGenAI {
            Mock Get-GenAITaskList { @() }
            Get-GenAIResumeCandidateTask | Should -BeNullOrEmpty
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAINextTaskStep' {
    It 'returns the first pending step by Index' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'done'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'pending'; Result = '' }
                @{ Index = 2; Description = 'c'; Status = 'pending'; Result = '' }
            ) }
            (Get-GenAINextTaskStep -Task $task).Index | Should -Be 1
        }
    }
    It 'skips done and skipped, returning the first failed' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'skipped'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'done'; Result = '' }
                @{ Index = 2; Description = 'c'; Status = 'failed'; Result = '' }
            ) }
            (Get-GenAINextTaskStep -Task $task).Index | Should -Be 2
        }
    }
    It 'returns null when every step is done or skipped' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'done'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'skipped'; Result = '' }
            ) }
            Get-GenAINextTaskStep -Task $task | Should -BeNullOrEmpty
        }
    }
    It 'returns null for an empty step list' {
        InModuleScope PowerGenAI {
            Get-GenAINextTaskStep -Task @{ Steps = @() } | Should -BeNullOrEmpty
        }
    }
    It 'honors Index order even when the array is unsorted' {
        InModuleScope PowerGenAI {
            $task = @{ Steps = @(
                @{ Index = 2; Description = 'c'; Status = 'pending'; Result = '' }
                @{ Index = 0; Description = 'a'; Status = 'pending'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'done'; Result = '' }
            ) }
            (Get-GenAINextTaskStep -Task $task).Index | Should -Be 0
        }
    }
}

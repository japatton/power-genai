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

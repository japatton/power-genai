BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIErrorExplanation (/explain-error)' {
    It 'explains pasted error text' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIErrorExplanation -CommandInput "Cannot bind argument to parameter 'Path'"
            $p | Should -Match 'Cannot bind argument'
            $p | Should -Match 'fix'
        }
    }
    It 'redacts secrets in the error text' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIErrorExplanation -CommandInput 'auth failed token=abc123'
            $p | Should -Match '\[REDACTED\]'
            $p | Should -Not -Match 'abc123'
        }
    }
    It 'falls back to a usage prompt when there is no error and no input' {
        InModuleScope PowerGenAI {
            $global:Error.Clear()
            Get-GenAIErrorExplanation -CommandInput '' | Should -Match '/explain-error'
        }
    }
    It 'is registered as a Prompt command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands['explain-error'].Type | Should -Be 'Prompt' }
    }
}

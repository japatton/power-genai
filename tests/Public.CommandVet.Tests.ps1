BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAICommandVet (/vet-command)' {
    It 'builds an analyze-without-running prompt containing the command' {
        InModuleScope PowerGenAI {
            $p = Invoke-GenAICommandVet -CommandInput 'Remove-Item C:\Data -Recurse -Force'
            $p | Should -Match 'WITHOUT running'
            $p | Should -Match 'Remove-Item C:\\Data'
        }
    }
    It 'redacts secrets in the command before sending' {
        InModuleScope PowerGenAI {
            $p = Invoke-GenAICommandVet -CommandInput 'connect --password=hunter2'
            $p | Should -Match '\[REDACTED\]'
            $p | Should -Not -Match 'hunter2'
        }
    }
    It 'returns a usage prompt on empty input' {
        InModuleScope PowerGenAI {
            Invoke-GenAICommandVet -CommandInput '' | Should -Match '/vet-command'
        }
    }
    It 'is registered as a Prompt command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands['vet-command'].Type | Should -Be 'Prompt'
        }
    }
}

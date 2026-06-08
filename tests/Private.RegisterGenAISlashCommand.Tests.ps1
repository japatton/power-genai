BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Register-GenAISlashCommand' {
    It 'stores a command keyed by name with default type Action' {
        InModuleScope PowerGenAI {
            Register-GenAISlashCommand -Name 'utest1' -Description 'desc one' -Action { 'x' }
            $script:GenAISlashCommands['utest1'].Type | Should -Be 'Action'
            $script:GenAISlashCommands['utest1'].Description | Should -Be 'desc one'
        }
    }

    It 'accepts the Prompt type' {
        InModuleScope PowerGenAI {
            Register-GenAISlashCommand -Name 'utest2' -Description 'd' -Type 'Prompt' -Action { 'p' }
            $script:GenAISlashCommands['utest2'].Type | Should -Be 'Prompt'
        }
    }

    It 'rejects an invalid type' {
        InModuleScope PowerGenAI {
            { Register-GenAISlashCommand -Name 'utest3' -Description 'd' -Type 'Bogus' -Action { } } |
                Should -Throw
        }
    }

    It 'overwrites an existing command on re-register' {
        InModuleScope PowerGenAI {
            Register-GenAISlashCommand -Name 'utest4' -Description 'first' -Action { }
            Register-GenAISlashCommand -Name 'utest4' -Description 'second' -Action { }
            $script:GenAISlashCommands['utest4'].Description | Should -Be 'second'
        }
    }
}

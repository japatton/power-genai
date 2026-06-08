BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAIModel' {
    It 'switches the active model' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIActiveModel = 'old-model'
            Set-GenAIModel -CommandInput 'new-model-x'
            $script:genAIActiveModel | Should -Be 'new-model-x'
        }
    }

    It 'reports the current model on empty input without changing it' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'keep-me'
            Mock Write-Host { }
            Set-GenAIModel -CommandInput ''
            $script:genAIActiveModel | Should -Be 'keep-me'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'keep-me' } -Times 1
        }
    }

    It 'trims whitespace from the new model id' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAIModel -CommandInput '  spaced-model  '
            $script:genAIActiveModel | Should -Be 'spaced-model'
        }
    }

    It 'registers the /model slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.Keys | Should -Contain 'model'
        }
    }
}

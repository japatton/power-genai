BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAISystemPrompt' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
        }
    }
    AfterEach {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
        }
    }
    It 'returns empty when nothing is set' {
        InModuleScope PowerGenAI { Get-GenAISystemPrompt | Should -Be '' }
    }
    It 'returns the project context alone' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'project facts'
            Get-GenAISystemPrompt | Should -Be 'project facts'
        }
    }
    It 'returns the role alone' {
        InModuleScope PowerGenAI {
            $script:genAIActiveRole = @{ Name = 'x'; System = 'be terse' }
            Get-GenAISystemPrompt | Should -Be 'be terse'
        }
    }
    It 'composes project context first, then role, blank-line joined' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'project facts'
            $script:genAIActiveRole = @{ Name = 'x'; System = 'be terse' }
            Get-GenAISystemPrompt | Should -Be ("project facts`n`nbe terse")
        }
    }
}

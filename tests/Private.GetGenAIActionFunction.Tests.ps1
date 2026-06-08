BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIActionFunction' {
    It 'finds a directly-called module function' {
        InModuleScope PowerGenAI {
            Get-GenAIActionFunction -Action { Get-GenAIModels } | Should -Be 'Get-GenAIModels'
        }
    }
    It 'strips a global: prefix' {
        InModuleScope PowerGenAI {
            Get-GenAIActionFunction -Action { param($CommandInput) global:Set-GenAIModel -CommandInput $CommandInput } |
                Should -Be 'Set-GenAIModel'
        }
    }
    It 'skips cmdlets and returns null when no function is invoked' {
        InModuleScope PowerGenAI {
            Get-GenAIActionFunction -Action { $script:x = @(); Write-Host 'hi' } | Should -BeNullOrEmpty
        }
    }
    It 'returns the function even when other cmdlets are called first' {
        InModuleScope PowerGenAI {
            Get-GenAIActionFunction -Action { Write-Host 'start'; Get-GenAIModels } | Should -Be 'Get-GenAIModels'
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAICommonPrefix' {
    It 'returns the longest common prefix of several items' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('models', 'model', 'mode') | Should -Be 'mode' }
    }
    It 'compares case-insensitively but preserves the first item casing' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('Models', 'models') | Should -Be 'Models' }
    }
    It 'returns empty when there is no common prefix' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('abc', 'xyz') | Should -Be '' }
    }
    It 'returns a single item unchanged' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('only') | Should -Be 'only' }
    }
    It 'returns empty for empty input' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @() | Should -Be '' }
    }
}

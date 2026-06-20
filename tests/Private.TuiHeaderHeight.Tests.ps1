# tests/Private.TuiHeaderHeight.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiHeaderHeight' {
    It 'returns the framed-panel header height (6)' {
        InModuleScope PowerGenAI { Get-GenAITuiHeaderHeight | Should -Be 6 }
    }
}

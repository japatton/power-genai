# tests/Private.ResolveTheme.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Resolve-GenAITheme' {
    It 'fills missing roles from default (partial theme inherits)' {
        InModuleScope PowerGenAI {
            $hc = Resolve-GenAITheme -Name 'high-contrast'
            $hc.Roles['fence'] | Should -Be @(128,128,128)   # not defined in high-contrast -> from default
            $hc.Roles['text']  | Should -Be @(255,255,255)   # high-contrast override wins
        }
    }
    It 'returns default for an unknown name' {
        InModuleScope PowerGenAI {
            (Resolve-GenAITheme -Name 'does-not-exist').Name | Should -Be 'default'
        }
    }
    It 'default resolves to itself with all roles' {
        InModuleScope PowerGenAI {
            (Resolve-GenAITheme -Name 'default').Roles['code'] | Should -Be @(0,255,255)
        }
    }
}

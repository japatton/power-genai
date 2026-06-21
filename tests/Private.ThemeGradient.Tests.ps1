# tests/Private.ThemeGradient.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Theme gradient roles' {
    It 'default theme defines gradient-from/gradient-to' {
        InModuleScope PowerGenAI {
            $d = (Get-GenAIThemeRegistry)['default']
            ($d.Roles['gradient-from'] -join ',') | Should -Be '59,194,212'
            ($d.Roles['gradient-to'] -join ',')   | Should -Be '212,59,180'
        }
    }
    It 'a theme without its own pair inherits the default gradient' {
        InModuleScope PowerGenAI {
            $t = Resolve-GenAITheme -Name 'mono'
            ($t.Roles['gradient-from'] -join ',') | Should -Be '59,194,212'
            ($t.Roles['gradient-to'] -join ',')   | Should -Be '212,59,180'
        }
    }
}

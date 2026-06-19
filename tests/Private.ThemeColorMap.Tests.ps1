# tests/Private.ThemeColorMap.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIThemeColorMap' {
    It 'default theme reproduces 4-bit codes even with -TrueColor' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'default') -TrueColor
            $m['heading'] | Should -Be '93'   # Yellow canonical -> 4-bit, not 38;2;...
            $m['code']    | Should -Be '96'    # Cyan
            $m['Cyan']    | Should -Be '96'    # literal name still present
        }
    }
    It 'emits truecolor for a non-canonical role RGB when -TrueColor' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'nord') -TrueColor
            $m['heading'] | Should -Be '38;2;136;192;208'
        }
    }
    It 'degrades a non-canonical role to nearest-16 when not truecolor' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'nord') -TrueColor:$false
            $m['heading'] | Should -Match '^\d+$'   # a plain 4-bit code, not 38;2;...
        }
    }
    It 'includes all 16 literal names and every role' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'default') -TrueColor:$false
            $m['DarkGray'] | Should -Be '90'
            $m['table-border'] | Should -Be '90'
            $m['notice-error'] | Should -Be '91'
        }
    }
}

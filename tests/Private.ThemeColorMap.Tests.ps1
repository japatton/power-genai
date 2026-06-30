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
    It 'emits a 48;2 background for a non-canonical -bg role on truecolor' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'panel-bg' = @(14,59,59) } }
            (Get-GenAIThemeColorMap -Theme $t -TrueColor)['panel-bg'] | Should -Be '48;2;14;59;59'
        }
    }
    It 'derives a 4-bit background (canonical fg + 10) for a canonical -bg role' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'panel-bg' = @(0,255,255) } }   # Cyan, fg 96
            (Get-GenAIThemeColorMap -Theme $t -TrueColor)['panel-bg'] | Should -Be '106'
        }
    }
    It 'degrades a non-canonical -bg role to nearest-16 background (fg + 10) when not truecolor' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'panel-bg' = @(14,59,59) } }   # nearest-16 Black (30)
            (Get-GenAIThemeColorMap -Theme $t -TrueColor:$false)['panel-bg'] | Should -Be '40'
        }
    }
    It 'still emits a foreground SGR for a non -bg role' {
        InModuleScope PowerGenAI {
            $t = @{ Roles = @{ 'code' = @(14,59,59) } }
            (Get-GenAIThemeColorMap -Theme $t -TrueColor)['code'] | Should -Be '38;2;14;59;59'
        }
    }
}

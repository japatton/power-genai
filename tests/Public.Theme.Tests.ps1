# tests/Public.Theme.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITheme (/theme)' {
    It 'registers the theme command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.Keys | Should -Contain 'theme' }
    }
    It 'switches the active theme by name' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAITuiState = $null
            Set-GenAITheme -CommandInput 'nord'
            $script:genAIActiveTheme.Name | Should -Be 'nord'
        }
    }
    It 'warns and does not change on an unknown name' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIActiveTheme = Resolve-GenAITheme -Name 'default'
            Set-GenAITheme -CommandInput 'bogus'
            $script:genAIActiveTheme.Name | Should -Be 'default'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'bogus|Unknown|not found' } -Times 1
        }
    }
    It 'lists themes (with the active one) on no arg' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIActiveTheme = Resolve-GenAITheme -Name 'default'
            Set-GenAITheme -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'nord' } -Times 1
        }
    }
    It 'recomputes the live TUI ColorMap and requests a repaint' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAITuiState = @{ Width = 40 }
            $script:genAITuiForceRepaint = $false
            Set-GenAITheme -CommandInput 'mono'
            $script:genAITuiState.ColorMap | Should -Not -BeNullOrEmpty
            $script:genAITuiForceRepaint | Should -BeTrue
        }
    }
}

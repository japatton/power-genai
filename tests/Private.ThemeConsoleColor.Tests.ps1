# tests/Private.ThemeConsoleColor.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIThemeConsoleColor' {
    It 'returns the canonical ConsoleColor for a default role' {
        InModuleScope PowerGenAI {
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'default') -Role 'heading' | Should -Be 'Yellow'
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'default') -Role 'code'    | Should -Be 'Cyan'
        }
    }
    It 'quantizes a truecolor role to the nearest ConsoleColor' {
        InModuleScope PowerGenAI {
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'solarized-dark') -Role 'glyph-err' | Should -Be 'Red'
        }
    }
    It 'falls back to Gray for an unknown role' {
        InModuleScope PowerGenAI {
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'default') -Role 'nope' | Should -Be 'Gray'
        }
    }
    It 'passes a literal ConsoleColor name through unchanged' {
        InModuleScope PowerGenAI {
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'default') -Role 'Red' | Should -Be 'Red'
        }
    }
}

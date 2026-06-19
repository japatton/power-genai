# tests/Private.ImportTheme.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Import-GenAITheme' {
    It 'loads built-ins and user theme files into $script:GenAIThemes' {
        InModuleScope PowerGenAI {
            $dir = Join-Path $TestDrive 'Themes'; New-Item -ItemType Directory -Path $dir | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'ocean.json') -Value '{ "roles": { "heading":"#10A0FF" } }'
            Import-GenAITheme -UserPath $dir
            $script:GenAIThemes.ContainsKey('default') | Should -BeTrue
            $script:GenAIThemes.ContainsKey('nord')    | Should -BeTrue
            $script:GenAIThemes.ContainsKey('ocean')   | Should -BeTrue
            $script:GenAIThemes['ocean'].Roles['heading'] | Should -Be @(16,160,255)
        }
    }
    It 'tolerates a missing user themes directory' {
        InModuleScope PowerGenAI {
            { Import-GenAITheme -UserPath (Join-Path $TestDrive 'nope') } | Should -Not -Throw
            $script:GenAIThemes.ContainsKey('default') | Should -BeTrue
        }
    }
}

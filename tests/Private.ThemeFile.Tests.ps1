# tests/Private.ThemeFile.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'ConvertFrom-GenAIThemeFile' {
    It 'parses hex and array colors and uses the filename as the name' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'ocean.json'
            Set-Content -LiteralPath $p -Value '{ "description":"d", "roles": { "heading":"#10A0FF", "code":[0,200,100] } }'
            $t = ConvertFrom-GenAIThemeFile -Path $p
            $t.Name | Should -Be 'ocean'
            $t.Roles['heading'] | Should -Be @(16,160,255)
            $t.Roles['code']    | Should -Be @(0,200,100)
        }
    }
    It 'drops unknown role keys and clamps out-of-range values' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'weird.json'
            Set-Content -LiteralPath $p -Value '{ "roles": { "bogus":"#FFFFFF", "text":[300,-5,40] } }'
            $t = ConvertFrom-GenAIThemeFile -Path $p
            $t.Roles.ContainsKey('bogus') | Should -BeFalse
            $t.Roles['text'] | Should -Be @(255,0,40)
        }
    }
    It 'drops a role with a non-numeric array color without throwing and keeps the rest' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'badarray.json'
            Set-Content -LiteralPath $p -Value '{ "roles": { "text":[10,"x",20], "code":[0,200,100] } }'
            { ConvertFrom-GenAIThemeFile -Path $p } | Should -Not -Throw
            $t = ConvertFrom-GenAIThemeFile -Path $p
            $t.Roles.ContainsKey('text') | Should -BeFalse
            $t.Roles['code'] | Should -Be @(0,200,100)
        }
    }
    It 'returns $null for invalid JSON without throwing' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'bad.json'
            Set-Content -LiteralPath $p -Value '{ not valid'
            { ConvertFrom-GenAIThemeFile -Path $p } | Should -Not -Throw
            (ConvertFrom-GenAIThemeFile -Path $p) | Should -BeNullOrEmpty
        }
    }
}

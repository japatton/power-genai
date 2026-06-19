# tests/Private.Nearest16.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIConsoleColorTable' {
    It 'returns 16 entries with Name/Rgb/Sgr' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIConsoleColorTable)
            $t.Count | Should -Be 16
            ($t | Where-Object Name -eq 'Cyan').Sgr | Should -Be 96
            ($t | Where-Object Name -eq 'Cyan').Rgb  | Should -Be @(0,255,255)
        }
    }
}
Describe 'ConvertTo-GenAINearest16' {
    It 'maps an exact canonical color to itself' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAINearest16 -Rgb @(0,255,255)).Name | Should -Be 'Cyan'
            (ConvertTo-GenAINearest16 -Rgb @(0,255,255)).Sgr  | Should -Be 96
        }
    }
    It 'maps a near color to the closest canonical' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAINearest16 -Rgb @(10,250,250)).Name | Should -Be 'Cyan'
            (ConvertTo-GenAINearest16 -Rgb @(250,10,10)).Name  | Should -Be 'Red'
            (ConvertTo-GenAINearest16 -Rgb @(20,20,20)).Name   | Should -Be 'Black'
        }
    }
}

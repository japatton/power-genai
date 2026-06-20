# tests/Private.Battery.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAIBattery' {
    It 'renders a charging healthy battery green with a bolt prefix' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 87 -Charging $true -Present $true
            $r.Text | Should -Be ([char]0x26A1 + ' 87%')
            $r.Role | Should -Be 'glyph-ok'
        }
    }
    It 'renders a low battery amber with no prefix when on battery' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 23 -Charging $false -Present $true
            $r.Text | Should -Be '23%'
            $r.Role | Should -Be 'notice-warn'
        }
    }
    It 'renders a critical battery red' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 8 -Charging $false -Present $true
            $r.Text | Should -Be '8%'
            $r.Role | Should -Be 'notice-error'
        }
    }
    It 'keeps the level color red even while charging when critical' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 8 -Charging $true -Present $true
            $r.Text | Should -Be ([char]0x26A1 + ' 8%')
            $r.Role | Should -Be 'notice-error'
        }
    }
    It 'returns empty text and role when no battery is present' {
        InModuleScope PowerGenAI {
            $r = Format-GenAIBattery -Percent 0 -Charging $false -Present $false
            $r.Text | Should -Be ''
            $r.Role | Should -Be ''
        }
    }
    It 'clamps out-of-range percentages' {
        InModuleScope PowerGenAI {
            (Format-GenAIBattery -Percent 150 -Charging $false -Present $true).Text | Should -Be '100%'
            (Format-GenAIBattery -Percent -5 -Charging $false -Present $true).Text | Should -Be '0%'
        }
    }
}

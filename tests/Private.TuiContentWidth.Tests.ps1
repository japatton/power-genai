# tests/Private.TuiContentWidth.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiContentWidth' {
    It 'returns full width when no SessionPanel key is present' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100 } | Should -Be 100
        }
    }
    It 'returns full width when the panel is not visible' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $false; Width = 28 } } | Should -Be 100
        }
    }
    It 'reserves panel width plus a separator column when visible and wide' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $true; Width = 28 } } | Should -Be 71
        }
    }
    It 'auto-hides (full width) below 50 columns' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 49; SessionPanel = @{ Visible = $true; Width = 28 } } | Should -Be 49
        }
    }
    It 'treats a zero/missing panel width as no split (full width)' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 100; SessionPanel = @{ Visible = $true; Width = 0 } } | Should -Be 100
        }
    }
    It 'reserves columns at the exact 50-column boundary' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 50; SessionPanel = @{ Visible = $true; Width = 28 } } | Should -Be 21
        }
    }
    It 'never returns less than 20 baseline for tiny widths' {
        InModuleScope PowerGenAI {
            Get-GenAITuiContentWidth -State @{ Width = 10 } | Should -Be 20
        }
    }
}

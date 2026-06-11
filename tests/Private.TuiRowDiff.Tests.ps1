BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiRowDiff' {
    It 'returns empty for identical frames' {
        InModuleScope PowerGenAI {
            @(Get-GenAITuiRowDiff -Previous @('a','b') -Current @('a','b')).Count | Should -Be 0
        }
    }
    It 'returns only the changed rows with their indexes' {
        InModuleScope PowerGenAI {
            $d = @(Get-GenAITuiRowDiff -Previous @('a','b','c') -Current @('a','X','c'))
            $d.Count | Should -Be 1
            $d[0].Row | Should -Be 1
            $d[0].Text | Should -Be 'X'
        }
    }
    It 'treats every row as changed when previous is empty (first frame)' {
        InModuleScope PowerGenAI {
            @(Get-GenAITuiRowDiff -Previous @() -Current @('a','b')).Count | Should -Be 2
        }
    }
    It 'emits all current rows when heights differ (resize)' {
        InModuleScope PowerGenAI {
            @(Get-GenAITuiRowDiff -Previous @('a','b','c') -Current @('a','b')).Count | Should -Be 2
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIConsoleColorTable' {
    It 'has 16 entries with the expected names and SGR codes' {
        InModuleScope PowerGenAI {
            $t = Get-GenAIConsoleColorTable
            @($t).Count | Should -Be 16
            $t[0].Name | Should -Be 'Black'
            $t[0].Sgr  | Should -Be 30
            $t[-1].Name | Should -Be 'White'
            $t[-1].Sgr  | Should -Be 97
        }
    }

    It 'reuses the same cached entries on repeated calls (built once)' {
        InModuleScope PowerGenAI {
            # PowerShell unrolls an array return and re-collects it into a fresh Object[]
            # wrapper on assignment, so the wrapper reference can never be identical across
            # calls without the unary comma operator -- and that operator makes the consumers'
            # `foreach ($c in Get-GenAIConsoleColorTable)` see a single wrapped item, which
            # breaks ConvertTo-GenAINearest16. The meaningful build-once guarantee is therefore
            # element-reference reuse: the same hashtable objects are handed back every call.
            $a = Get-GenAIConsoleColorTable
            $b = Get-GenAIConsoleColorTable
            [System.Object]::ReferenceEquals($a[0], $b[0]) | Should -BeTrue
            [System.Object]::ReferenceEquals($a[15], $b[15]) | Should -BeTrue
        }
    }

    It 'still drives the nearest-16 quantizer correctly' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAINearest16 -Rgb @(10, 250, 250)).Name | Should -Be 'Cyan'
        }
    }
}

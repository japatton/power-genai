BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGradientText' {
    It 'emits one 24-bit color code per character and a trailing reset' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $s = Get-GenAIGradientText -Text 'abc' -Phase 0
            ([regex]::Matches($s, [regex]::Escape("$e[38;2;"))).Count | Should -Be 3
            $s.EndsWith("$e[0m") | Should -BeTrue
            ($s -replace "$e\[[0-9;]*m", '') | Should -Be 'abc'
        }
    }
    It 'is deterministic and phase-sensitive' {
        InModuleScope PowerGenAI {
            (Get-GenAIGradientText -Text 'PowerGenAI' -Phase 0.3) | Should -Be (Get-GenAIGradientText -Text 'PowerGenAI' -Phase 0.3)
            (Get-GenAIGradientText -Text 'PowerGenAI' -Phase 0.0) | Should -Not -Be (Get-GenAIGradientText -Text 'PowerGenAI' -Phase 0.5)
        }
    }
    It 'handles a single character without dividing by zero' {
        InModuleScope PowerGenAI {
            { Get-GenAIGradientText -Text 'X' -Phase 0.5 } | Should -Not -Throw
        }
    }
}

Describe 'Get-GenAISpinnerFrame' {
    It 'returns 10 distinct braille frames and wraps modulo 10' {
        InModuleScope PowerGenAI {
            $frames = 0..9 | ForEach-Object { Get-GenAISpinnerFrame -Index $_ }
            ($frames | Select-Object -Unique).Count | Should -Be 10
            Get-GenAISpinnerFrame -Index 10 | Should -Be (Get-GenAISpinnerFrame -Index 0)
            Get-GenAISpinnerFrame -Index 23 | Should -Be (Get-GenAISpinnerFrame -Index 3)
        }
    }
}

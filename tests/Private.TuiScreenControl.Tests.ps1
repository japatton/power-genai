BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiScreenControl' {
    It 'Full enter uses the alternate screen' {
        InModuleScope PowerGenAI {
            $s = Get-GenAITuiScreenControl -Action 'Enter' -Safe $false
            $s | Should -BeLike "*``[?1049h*"
            $s | Should -BeLike "*``[?25l*"
        }
    }
    It 'Full exit pops the alternate screen' {
        InModuleScope PowerGenAI {
            (Get-GenAITuiScreenControl -Action 'Exit' -Safe $false) | Should -BeLike "*``[?1049l*"
        }
    }
    It 'Safe enter clears the main buffer and never touches the alternate screen' {
        InModuleScope PowerGenAI {
            $s = Get-GenAITuiScreenControl -Action 'Enter' -Safe $true
            $s | Should -BeLike "*``[2J*"
            $s | Should -BeLike "*``[H*"
            $s | Should -BeLike "*``[?25l*"
            $s | Should -Not -BeLike "*1049*"
        }
    }
    It 'Safe exit shows the cursor and never touches the alternate screen' {
        InModuleScope PowerGenAI {
            $s = Get-GenAITuiScreenControl -Action 'Exit' -Safe $true
            $s | Should -BeLike "*``[?25h*"
            $s | Should -Not -BeLike "*1049*"
        }
    }
}

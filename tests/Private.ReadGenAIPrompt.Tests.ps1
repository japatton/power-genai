BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Read-GenAIPrompt' {
    It 'is a Read-Host passthrough in classic mode' {
        InModuleScope PowerGenAI {
            $script:genAITuiActive = $false
            Mock Read-Host { 'typed answer' }
            Read-GenAIPrompt -Prompt 'Enter a thing' | Should -Be 'typed answer'
            Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Enter a thing' }
        }
    }
    It 'falls back to Read-Host when TUI is active but state is missing' {
        InModuleScope PowerGenAI {
            $script:genAITuiActive = $true
            $script:genAITuiState = $null
            Mock Read-Host { 'fallback' }
            try {
                Read-GenAIPrompt -Prompt 'x' | Should -Be 'fallback'
            } finally {
                $script:genAITuiActive = $false
            }
        }
    }
}

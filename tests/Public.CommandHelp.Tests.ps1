BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Show-GenAICommandHelp (/man)' {
    It 'renders the comment-based help for a known command' {
        InModuleScope PowerGenAI {
            $script:captured = @()
            Mock Write-Host { $script:captured += [string]$Object }
            Show-GenAICommandHelp -CommandInput 'models'
            ($script:captured -join "`n") | Should -Match 'genai\.mil'
        }
    }
    It 'shows usage on empty input' {
        InModuleScope PowerGenAI {
            $script:captured = @()
            Mock Write-Host { $script:captured += [string]$Object }
            Show-GenAICommandHelp -CommandInput ''
            ($script:captured -join ' ') | Should -Match 'Usage'
        }
    }
    It 'reports an unknown command' {
        InModuleScope PowerGenAI {
            $script:captured = @()
            Mock Write-Host { $script:captured += [string]$Object }
            Show-GenAICommandHelp -CommandInput 'definitely-not-a-command'
            ($script:captured -join ' ') | Should -Match 'Unknown command'
        }
    }
    It 'falls back to the description when there is no backing function' {
        InModuleScope PowerGenAI {
            $script:captured = @()
            Mock Write-Host { $script:captured += [string]$Object }
            Show-GenAICommandHelp -CommandInput 'clear'
            ($script:captured -join ' ') | Should -Match 'no detailed help'
        }
    }
}

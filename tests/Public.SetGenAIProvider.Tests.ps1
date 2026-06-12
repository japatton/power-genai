BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAIProvider (/provider)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIProvider = $null
            $script:genAIClaudeSessionId = 'leftover'
            $script:genAIJsonModeSupported = $true
        }
    }
    AfterEach { InModuleScope PowerGenAI { $script:genAIProvider = $null } }
    It 'is registered as /provider' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('provider') | Should -BeTrue
        }
    }
    It 'lists providers with the active one marked when called bare' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAIProvider -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'stark' }
        }
    }
    It 'switches provider and resets per-provider session state' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAIProvider -CommandInput 'ollama'
            $script:genAIProvider.Name | Should -Be 'ollama'
            $script:genAIClaudeSessionId | Should -BeNullOrEmpty
            $null -eq $script:genAIJsonModeSupported | Should -BeTrue
        }
    }
    It 'reports an actionable error for unconfigured providers without switching' {
        InModuleScope PowerGenAI {
            $script:savedW = @{ U = $env:POWERGENAI_OPENWEBUI_URL; K = $env:POWERGENAI_OPENWEBUI_KEY }
            $env:POWERGENAI_OPENWEBUI_URL = $null; $env:POWERGENAI_OPENWEBUI_KEY = $null
            try {
                Mock Write-Host { }
                Set-GenAIProvider -CommandInput 'openwebui'
                $null -eq $script:genAIProvider | Should -BeTrue
                Should -Invoke Write-Host -ParameterFilter { $Object -match 'POWERGENAI_OPENWEBUI_URL' }
            } finally {
                $env:POWERGENAI_OPENWEBUI_URL = $script:savedW.U
                $env:POWERGENAI_OPENWEBUI_KEY = $script:savedW.K
            }
        }
    }
}

Describe 'buildfeature guards the cli provider' {
    It 'aborts with a notice and makes no calls when claude is active' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            try {
                Mock Write-Host { }
                Mock Invoke-GenAIRestCall { }
                Mock Invoke-GenAIClaudeCliProcess { }
                Mock Read-GenAIPrompt { 'should-not-be-asked' }
                New-GenAIFeature -Description 'anything'
                Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
                Should -Invoke Invoke-GenAIClaudeCliProcess -Times 0 -Exactly
                Should -Invoke Read-GenAIPrompt -Times 0 -Exactly
                Should -Invoke Write-Host -ParameterFilter { $Object -match 'http provider' }
            } finally { $script:genAIProvider = $null }
        }
    }
}

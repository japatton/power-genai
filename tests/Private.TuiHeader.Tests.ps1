BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAITuiHeader' {
    It 'refreshes model, stream, JSON tri-state, and turns from script state' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'switched-model'
            $script:genAIStreamEnabled = $false
            $script:genAIJsonModeSupported = $null
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' },
                @{ role = 'user'; content = 'c' }, @{ role = 'assistant'; content = 'd' }
            )
            $st = @{ Header = @{ Version = '2.0.0'; Model = 'old'; Turns = 0; Tokens = 5; StreamOn = $true; JsonMode = 'on'; LastTurnSeconds = $null } }
            Update-GenAITuiHeader -State $st
            $st.Header.Model | Should -Be 'switched-model'
            $st.Header.StreamOn | Should -BeFalse
            $st.Header.JsonMode | Should -Be '?'
            $st.Header.Turns | Should -Be 2
            $st.Header.Tokens | Should -Be 5
        }
    }
    It 'maps the JSON probe boolean states' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true; $script:genAIChatHistory = @()
            $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null } }
            $script:genAIJsonModeSupported = $true
            Update-GenAITuiHeader -State $st
            $st.Header.JsonMode | Should -Be 'on'
            $script:genAIJsonModeSupported = $false
            Update-GenAITuiHeader -State $st
            $st.Header.JsonMode | Should -Be 'off'
        }
    }
    It 'prefixes the model with the provider name when not stark' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'llama3.2:3b'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIProvider = @{ Name = 'ollama'; Kind = 'http' }
            try {
                $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null } }
                Update-GenAITuiHeader -State $st
                $st.Header.Model | Should -Be 'ollama:llama3.2:3b'
            } finally { $script:genAIProvider = $null }
        }
    }
}

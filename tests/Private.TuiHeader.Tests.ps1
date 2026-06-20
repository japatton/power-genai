BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAITuiHeader' {
    It 'refreshes model, stream, JSON tri-state, and turns from script state' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Present = $false; Percent = 0; Charging = $false } }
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
            Mock Get-GenAIBatteryStatus { @{ Present = $false; Percent = 0; Charging = $false } }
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
            Mock Get-GenAIBatteryStatus { @{ Present = $false; Percent = 0; Charging = $false } }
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
    It 'sets the header clock to HH:mm' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Present = $false; Percent = 0; Charging = $false } }
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $st = @{ Header = @{ Version=''; Model=''; Turns=0; Tokens=0; StreamOn=$false; JsonMode='?'; LastTurnSeconds=$null; BatteryText=''; BatteryRole=''; Clock='' } }
            Update-GenAITuiHeader -State $st
            $st.Header.Clock | Should -Match '^\d{2}:\d{2}$'
        }
    }
}

Describe 'Update-GenAITuiHeader battery' {
    It 'sets battery header fields from the probe' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIBatteryProbe = $null
            Mock Get-GenAIBatteryStatus { @{ Present = $true; Percent = 87; Charging = $true } }
            $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = '' } }
            Update-GenAITuiHeader -State $st
            $st.Header.BatteryText | Should -Be ([char]0x26A1 + ' 87%')
            $st.Header.BatteryRole | Should -Be 'glyph-ok'
        }
    }
    It 'throttles the probe to one call within the 30s window' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIBatteryProbe = $null
            Mock Get-GenAIBatteryStatus { @{ Present = $true; Percent = 50; Charging = $false } }
            $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = '' } }
            Update-GenAITuiHeader -State $st
            Update-GenAITuiHeader -State $st
            Should -Invoke Get-GenAIBatteryStatus -Times 1 -Exactly
        }
    }
    It 're-probes after the cache ages past 30s' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'm'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIBatteryProbe = @{ At = (Get-Date).AddSeconds(-60); Status = @{ Present = $true; Percent = 50; Charging = $false } }
            Mock Get-GenAIBatteryStatus { @{ Present = $true; Percent = 90; Charging = $true } }
            $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = '' } }
            Update-GenAITuiHeader -State $st
            Should -Invoke Get-GenAIBatteryStatus -Times 1 -Exactly
            $st.Header.BatteryText | Should -Be ([char]0x26A1 + ' 90%')
        }
    }
}

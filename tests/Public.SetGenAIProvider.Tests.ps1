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

Describe 'buildfeature works on the cli provider' {
    BeforeEach {
        $script:bfTmp = Join-Path ([System.IO.Path]::GetTempPath()) ('pgai_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:bfTmp 'Public') -Force | Out-Null
    }
    AfterEach {
        if ($script:bfTmp -and (Test-Path $script:bfTmp)) { Remove-Item $script:bfTmp -Recurse -Force }
        InModuleScope PowerGenAI { $script:genAIProvider = $null }
    }

    It 'with the cli provider active, Test-GenAIJsonModeSupport is NOT invoked, the feature saves, and the audit contains the provider' {
        $tmp = $script:bfTmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet someone`n`n${f}powershell`nWrite-Host `"hi `$CommandInput`"`n${f}"
            $okJson = @{ type = 'result'; is_error = $false; result = $good } | ConvertTo-Json -Depth 3
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $true }   # would force json mode if called -- should NOT be called
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $okJson } }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet someone'

            # Probe must not have been called
            Should -Invoke Test-GenAIJsonModeSupport -Times 0 -Exactly

            # Feature file must be saved
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue

            # Audit must record provider = 'claude'
            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw
            $audit | Should -Match '"provider":"claude"'
        }
    }
}

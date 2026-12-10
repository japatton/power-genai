BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIBasePrompt' {
    It 'states the date as a weekday and an ISO date, never a time' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIBasePrompt -Date ([datetime]'2026-12-10T23:59:58') -Platform 'Windows' -PowerShellVersion '7.6'
            $p | Should -Match 'Today is Thursday, 2026-12-10\.'
            $p | Should -Not -Match '23:59'
        }
    }
    It 'is identical for two moments on the same day (it must not change turn to turn)' {
        InModuleScope PowerGenAI {
            $a = Get-GenAIBasePrompt -Date ([datetime]'2026-12-10T08:00:00') -Platform 'Linux' -PowerShellVersion '7.6' -Interactive
            $b = Get-GenAIBasePrompt -Date ([datetime]'2026-12-10T17:30:00') -Platform 'Linux' -PowerShellVersion '7.6' -Interactive
            $a | Should -BeExactly $b
        }
    }
    It 'writes the weekday in English whatever the host culture' {
        InModuleScope PowerGenAI {
            $saved = [System.Globalization.CultureInfo]::CurrentCulture
            try {
                [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
                Get-GenAIBasePrompt -Date ([datetime]'2026-12-10') -Platform 'Windows' -PowerShellVersion '7.6' | Should -Match 'Thursday'
            } finally { [System.Globalization.CultureInfo]::CurrentCulture = $saved }
        }
    }
    It 'names the shell and platform it was given' {
        InModuleScope PowerGenAI {
            Get-GenAIBasePrompt -Platform 'Windows' -PowerShellVersion '7.6' | Should -Match 'PowerShell 7\.6 on Windows'
        }
    }
    It 'defaults to the running platform and shell' {
        InModuleScope PowerGenAI {
            $plat = if ($IsWindows) { 'Windows' } elseif ($IsMacOS) { 'macOS' } else { 'Linux' }
            Get-GenAIBasePrompt | Should -Match ("PowerShell $($PSVersionTable.PSVersion.Major)\.$($PSVersionTable.PSVersion.Minor) on $plat")
        }
    }
    It 'tells the model it cannot run or read anything itself' {
        InModuleScope PowerGenAI { Get-GenAIBasePrompt | Should -Match 'cannot run commands, open files or browse' }
    }
    It 'describes the display only for an interactive session' {
        InModuleScope PowerGenAI {
            Get-GenAIBasePrompt -Interactive | Should -Match 'renders Markdown'
            Get-GenAIBasePrompt | Should -Not -Match 'renders Markdown'
        }
    }
    It 'carries no path, user name or machine name' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIBasePrompt -Interactive
            $p | Should -Not -Match ([regex]::Escape([Environment]::UserName))
            $p | Should -Not -Match ([regex]::Escape([Environment]::MachineName))
            $p | Should -Not -Match ([regex]::Escape((Get-Location).Path))
        }
    }
}

Describe 'Get-GenAIOutboundSystemPrompt' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = $null
            $script:GenAIMemoryIndex = $null
            $script:GenAIRecalledBlock = $null
            $script:genAIActiveRole = $null
            $script:genAITuiActive = $false
            $script:genAITuiState = $null
        }
    }
    AfterEach { InModuleScope PowerGenAI { $script:genAITuiActive = $false; $script:genAITuiState = $null; $script:genAIActiveRole = $null; $script:genAIProjectContext = $null } }

    It 'is the base prompt alone when the user configured nothing' {
        InModuleScope PowerGenAI {
            Get-GenAIOutboundSystemPrompt | Should -BeExactly (Get-GenAIBasePrompt)
            Get-GenAISystemPrompt | Should -Be '' -Because 'the standing prompt keeps its own meaning'
        }
    }
    It 'puts the base first and everything the user configured after it' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'project facts'
            $script:genAIActiveRole = @{ Name = 'r'; System = 'be terse' }
            Get-GenAIOutboundSystemPrompt | Should -BeExactly ((Get-GenAIBasePrompt) + "`n`nproject facts`n`nbe terse")
        }
    }
    It 'includes the display sentence only while the TUI is up' {
        InModuleScope PowerGenAI {
            Get-GenAIOutboundSystemPrompt | Should -Not -Match 'renders Markdown'
            $script:genAITuiActive = $true
            $script:genAITuiState = @{ Lines = @() }
            Get-GenAIOutboundSystemPrompt | Should -Match 'renders Markdown'
        }
    }
    It '/context counts the base prompt in its standing figure' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            $script:out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:out.Add([string]$Object) }
            Set-GenAIContext
            $line = @($script:out | Where-Object { $_ -match 'standing:' })[0]
            $line | Should -Match 'base prompt'
            $expected = [int][Math]::Ceiling((Get-GenAIBasePrompt).Length / 4.0)
            $line | Should -Match "~$expected tokens"
        }
    }
}

Describe 'cached prompt tokens' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAISessionUsage = $null; $script:genAILastUsage = $null } }
    AfterEach { InModuleScope PowerGenAI { $script:genAISessionUsage = $null } }

    It 'Get-GenAIUsageCachedToken reads prompt_tokens_details.cached_tokens' {
        InModuleScope PowerGenAI {
            $u = [pscustomobject]@{ prompt_tokens = 100; prompt_tokens_details = [pscustomobject]@{ cached_tokens = 80 } }
            Get-GenAIUsageCachedToken -Usage $u | Should -Be 80
        }
    }
    It 'returns $null - not 0 - when the provider did not report it' {
        InModuleScope PowerGenAI {
            $null -eq (Get-GenAIUsageCachedToken -Usage ([pscustomobject]@{ prompt_tokens = 100 })) | Should -BeTrue
            $null -eq (Get-GenAIUsageCachedToken -Usage $null) | Should -BeTrue
            $null -eq (Get-GenAIUsageCachedToken -Usage ([pscustomobject]@{ prompt_tokens_details = [pscustomobject]@{ audio_tokens = 0 } })) | Should -BeTrue
        }
    }
    It 'a reported zero is a zero' {
        InModuleScope PowerGenAI {
            Get-GenAIUsageCachedToken -Usage ([pscustomobject]@{ prompt_tokens_details = [pscustomobject]@{ cached_tokens = 0 } }) | Should -Be 0
        }
    }
    It '/usage shows the cached line once it has been reported, with the share of prompt tokens' {
        InModuleScope PowerGenAI {
            Add-GenAISessionUsage -Usage ([pscustomobject]@{ prompt_tokens = 1000; completion_tokens = 10; total_tokens = 1010; prompt_tokens_details = [pscustomobject]@{ cached_tokens = 750 } })
            Add-GenAISessionUsage -Usage ([pscustomobject]@{ prompt_tokens = 1000; completion_tokens = 10; total_tokens = 1010; prompt_tokens_details = [pscustomobject]@{ cached_tokens = 250 } })
            $script:out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:out.Add([string]$Object) }
            Get-GenAIUsage
            @($script:out | Where-Object { $_ -match 'Cached prompt:\s+1000 \(50% of prompt tokens' }).Count | Should -Be 1
        }
    }
    It '/usage says nothing about caching when the provider never reported it' {
        InModuleScope PowerGenAI {
            Add-GenAISessionUsage -Usage ([pscustomobject]@{ prompt_tokens = 1000; completion_tokens = 10; total_tokens = 1010 })
            $script:out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:out.Add([string]$Object) }
            Get-GenAIUsage
            @($script:out | Where-Object { $_ -match 'Cached prompt' }).Count | Should -Be 0
        }
    }
}

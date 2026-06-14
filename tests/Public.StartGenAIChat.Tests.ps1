BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Start-GenAIChat dispatcher routing' {
    It 'routes a ! prefix to the native command runner, not the gateway' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('!Get-Date'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Invoke-GenAINativeCommand { }
            Mock Invoke-GenAIRestCall { }
            Mock Invoke-GenAIStreamCall { }

            Start-GenAIChat -Stream:$false -PersistHistory:$false -Classic

            Should -Invoke Invoke-GenAINativeCommand -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }

    It 'sends plain text to the gateway and commits both turns to history (buffered)' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('hello there'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Format-AIResponse { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'hi back' }

            Start-GenAIChat -Stream:$false -PersistHistory:$false -Classic

            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIChatHistory[0].role | Should -Be 'user'
            $script:genAIChatHistory[1].role | Should -Be 'assistant'
        }
    }

    It 'does not poison history when the gateway call fails (buffered)' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('will fail'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Invoke-GenAIRestCall { throw 'gateway down' }

            Start-GenAIChat -Stream:$false -PersistHistory:$false -Classic

            $script:genAIChatHistory.Count | Should -Be 0
        }
    }

    It 'runs an Action slash command (/models) without calling the gateway' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('/models'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Get-GenAIModels { }
            Mock Invoke-GenAIRestCall { }
            Mock Invoke-GenAIStreamCall { }

            Start-GenAIChat -Stream:$false -PersistHistory:$false -Classic

            Should -Invoke Get-GenAIModels -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }

    It 'auto-falls back to classic with a notice when the TUI cannot start' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Test-GenAITuiSupported { $false }

            Start-GenAIChat -Stream:$false -PersistHistory:$false

            Should -Invoke Read-GenAILine -Times 1 -Exactly
            @($script:GenAITuiModalCommands) | Should -Not -Contain 'buildfeature'
            @($script:genAIInteractiveCommands) | Should -Contain 'buildfeature'
        }
    }

    It 'registers /classic and /copy commands' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('classic') | Should -BeTrue
            $script:GenAISlashCommands.ContainsKey('copy') | Should -BeTrue
        }
    }
    It '/copy puts the last assistant reply on the clipboard' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'q' },
                @{ role = 'assistant'; content = 'the answer' }
            )
            Mock Set-Clipboard { }
            Mock Write-Host { }
            & $script:GenAISlashCommands['copy'].Action ''
            Should -Invoke Set-Clipboard -Times 1 -Exactly -ParameterFilter { $Value -eq 'the answer' }
        }
    }
}

Describe 'Start-GenAIChat streaming' {
    It 'streams the reply when enabled and commits it to history' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('hello'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Invoke-GenAIStreamCall { 'streamed reply' }
            Mock Invoke-GenAIRestCall { }

            Start-GenAIChat -Stream:$true -PersistHistory:$false -Classic

            Should -Invoke Invoke-GenAIStreamCall -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
            $script:genAIChatHistory[-1].role | Should -Be 'assistant'
            $script:genAIChatHistory[-1].content | Should -Be 'streamed reply'
        }
    }

    It 'falls back to the buffered request when streaming throws' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('hello'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Format-AIResponse { }
            Mock Invoke-GenAIStreamCall { throw 'no stream' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'buffered reply' }

            Start-GenAIChat -Stream:$true -PersistHistory:$false -Classic

            Should -Invoke Invoke-GenAIStreamCall -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            $script:genAIChatHistory[-1].content | Should -Be 'buffered reply'
        }
    }
}

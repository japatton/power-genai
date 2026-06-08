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
            Mock Write-Host { }
            Mock Invoke-GenAINativeCommand { }
            Mock Invoke-GenAIRestCall { }

            Start-GenAIChat

            Should -Invoke Invoke-GenAINativeCommand -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }

    It 'sends plain text to the gateway and commits both turns to history' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('hello there'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Write-Host { }
            Mock Format-AIResponse { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'hi back' }

            Start-GenAIChat

            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIChatHistory[0].role | Should -Be 'user'
            $script:genAIChatHistory[1].role | Should -Be 'assistant'
        }
    }

    It 'does not poison history when the gateway call fails' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('will fail'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Write-Host { }
            Mock Invoke-GenAIRestCall { throw 'gateway down' }

            Start-GenAIChat

            $script:genAIChatHistory.Count | Should -Be 0
        }
    }

    It 'runs an Action slash command (/models) without calling the gateway' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('/models'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Write-Host { }
            Mock Get-GenAIModels { }
            Mock Invoke-GenAIRestCall { }

            Start-GenAIChat

            Should -Invoke Get-GenAIModels -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }
}

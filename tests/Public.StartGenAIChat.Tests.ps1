BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Start-GenAIChat dispatcher routing' {
    It 'routes a ! prefix to the native command runner, not the gateway' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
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
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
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
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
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
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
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
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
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
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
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
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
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

Describe 'Start-GenAIChat session activation' {
    It 'creates and activates a default session when none exist' {
        InModuleScope PowerGenAI {
            $script:root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:root }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $true }
            Mock Invoke-GenAITuiLoop { $true }   # end immediately
            Start-GenAIChat | Out-Null
            $script:genAIActiveSession | Should -Not -BeNullOrEmpty
            $script:genAIActiveSession.Name | Should -Be 'default'
        }
    }
    It 'activates the most-recently-used session when one exists' {
        InModuleScope PowerGenAI {
            $script:root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:root }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $true }; Mock Invoke-GenAITuiLoop { $true }
            # useTui is true here, so startup reaches the launch picker; mock it to resume 'recent'
            # (the picker shell needs a real console / ReadKey, which is unavailable under Pester).
            Mock Show-GenAISessionPicker { @{ Action = 'resume'; Name = 'recent' } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'recent' -WorkingDir $p -Model 'm' -Now '2026-06-18T10:00:00')
            Start-GenAIChat | Out-Null
            $script:genAIActiveSession.Name | Should -Be 'recent'
        }
    }
    It 'persists the active session conversation on a normal classic exit' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }; Mock Write-Host { }
            Mock Test-GenAITuiSupported { $false }   # force the classic loop
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('hello there'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'hi back' }

            Start-GenAIChat -Stream:$false -PersistHistory:$false | Out-Null

            $script:genAIActiveSession | Should -Not -BeNullOrEmpty
            $saved = Import-GenAISession -Name $script:genAIActiveSession.Name
            @($saved.Messages).Count | Should -Be 2
            $saved.Messages[0].role | Should -Be 'user'
            $saved.Messages[1].role | Should -Be 'assistant'
        }
    }
}

Describe 'Start-GenAIChat TUI session-state initialization' {
    # Regression: the session vars the TUI loop reads (and its turns depend on) must be initialized
    # BEFORE Invoke-GenAITuiLoop is entered - not only on the classic fall-through path.
    It 'initializes model/stream/history before entering the TUI loop' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            Mock Invoke-GenAIConversationMigration { 0 }
            Mock Show-GenAIBanner { }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Test-GenAITuiSupported { $true }

            # Force a clean slate so a leftover value can't mask the bug.
            $script:genAIActiveModel = $null
            $script:genAIStreamEnabled = $null
            $script:genAIChatHistory = $null
            $script:genAIInputHistory = $null

            $script:capModel = $null; $script:capStream = $null; $script:capHist = 'unset'; $script:capInput = 'unset'
            Mock Invoke-GenAITuiLoop {
                $script:capModel = $script:genAIActiveModel
                $script:capStream = $script:genAIStreamEnabled
                $script:capHist = $script:genAIChatHistory
                $script:capInput = $script:genAIInputHistory
                return $true   # session ended in the TUI
            }

            Start-GenAIChat -Model 'init-probe-model' -Stream:$true -PersistHistory:$false | Out-Null

            Should -Invoke Invoke-GenAITuiLoop -Times 1 -Exactly
            $script:capModel  | Should -Be 'init-probe-model'
            $script:capStream | Should -BeTrue
            $script:capHist   | Should -Not -Be 'unset'   # assigned (to @())
            @($script:capInput).Count | Should -Be 0       # assigned to an (empty) array, not $null
        }
    }
}

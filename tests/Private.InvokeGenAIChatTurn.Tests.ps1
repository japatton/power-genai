BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIChatTurn' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'test-model'
            $script:genAIStreamEnabled = $true
            $script:genAIShowTokens = $false
            $script:genAILastUsage = $null
        }
    }

    It 'streams a reply through OnLine and commits both turns' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIStreamCall {
                & $OnChunk "hello`nworld"
                'hello world full'
            }
            Mock Invoke-GenAIRestCall { }
            $script:got = [System.Collections.Generic.List[string]]::new()
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
            $r | Should -Be 'hello world full'
            $script:got -contains 'hello' | Should -BeTrue
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIChatHistory[1].content | Should -Be 'hello world full'
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }
    It 'falls back to buffered and emits its lines via OnLine' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIStreamCall { throw 'no stream' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content "line one`nline two" }
            $script:got = [System.Collections.Generic.List[string]]::new()
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
            $r | Should -Be "line one`nline two"
            $script:got -contains 'line one' | Should -BeTrue
            $script:genAIChatHistory.Count | Should -Be 2
        }
    }
    It 'returns null and does not poison history when both paths fail' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIStreamCall { throw 'no stream' }
            Mock Invoke-GenAIRestCall { throw 'gateway down' }
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $null -eq $r | Should -BeTrue
            $script:genAIChatHistory.Count | Should -Be 0
        }
    }
    It 'respects streaming-disabled (buffered only)' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Invoke-GenAIStreamCall { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'buffered' }
            Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'buffered'
            Should -Invoke Invoke-GenAIStreamCall -Times 0 -Exactly
        }
    }
    It 'sends a flat messages array (502 regression guard at the new seam)' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Invoke-GenAIRestCall {
                $json = @{ model = 'm'; messages = $Body.messages } | ConvertTo-Json -Depth 10
                if ($json -match '"messages":\s*\[\s*\[') { throw 'NESTED' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
        }
    }
    It 'routes to the claude CLI turn when the cli provider is active' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            try {
                Mock Invoke-GenAIClaudeTurn { 'cli reply' }
                Mock Invoke-GenAIStreamCall { }
                Mock Invoke-GenAIRestCall { }
                $script:got = [System.Collections.Generic.List[string]]::new()
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
                $r | Should -Be 'cli reply'
                $script:got -contains 'cli reply' | Should -BeTrue
                $script:genAIChatHistory.Count | Should -Be 2
                Should -Invoke Invoke-GenAIStreamCall -Times 0 -Exactly
                Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
            } finally { $script:genAIProvider = $null }
        }
    }
    It 'cli provider failure emits a red line and does not poison history' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            try {
                Mock Invoke-GenAIClaudeTurn { throw 'claude CLI error: overloaded' }
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
                $null -eq $r | Should -BeTrue
                $script:genAIChatHistory.Count | Should -Be 0
            } finally { $script:genAIProvider = $null }
        }
    }
}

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
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
            $script:genAIPendingAttachment = $null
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
            $script:genAIStreamEnabled = $false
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
    It 'streams the claude reply through OnLine when streaming is on (cli provider)' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $script:genAIStreamEnabled = $true
            try {
                Mock Invoke-GenAIClaudeTurn {
                    & $OnChunk "stream`n"; & $OnChunk 'ed'
                    'streamed'
                }
                $script:got = [System.Collections.Generic.List[string]]::new()
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
                $r | Should -Be 'streamed'
                $script:got -contains 'stream' | Should -BeTrue
                $script:genAIChatHistory.Count | Should -Be 2
            } finally { $script:genAIProvider = $null; $script:genAIStreamEnabled = $true }
        }
    }
    It 'falls back to buffered when the claude stream throws (cli provider)' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $script:genAIStreamEnabled = $true
            try {
                $script:calls = 0
                Mock Invoke-GenAIClaudeTurn {
                    $script:calls++
                    if ($null -ne $OnChunk) { throw 'no stream' }
                    'buffered reply'
                }
                $script:got = [System.Collections.Generic.List[string]]::new()
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
                $r | Should -Be 'buffered reply'
                $script:got -contains 'buffered reply' | Should -BeTrue
                $script:calls | Should -Be 2
            } finally { $script:genAIProvider = $null; $script:genAIStreamEnabled = $true }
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
    It 'prepends the standing system prompt as the first outbound message' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIActiveRole = @{ Name = 'r'; System = 'be terse' }
            Mock Invoke-GenAIRestCall {
                if ($Body.messages[0].role -ne 'system' -or $Body.messages[0].content -ne 'be terse') { throw 'NO SYSTEM' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
            $script:genAIChatHistory[0].role | Should -Be 'user'   # standing system never enters history
        }
    }
    It 'sends no system message when neither role nor context is set' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Invoke-GenAIRestCall {
                if ($Body.messages[0].role -eq 'system') { throw 'UNEXPECTED SYSTEM' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
        }
    }
    It 'consumes a pending attachment on success and keeps it on failure' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIPendingAttachment = @{ Path = 'C:\t\log.txt'; Content = 'LINE-A' }
            Mock Invoke-GenAIRestCall { throw 'down' }
            [void](Invoke-GenAIChatTurn -UserInput 'analyze' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) })
            $null -eq $script:genAIPendingAttachment | Should -BeFalse   # kept for retry

            Mock Invoke-GenAIRestCall {
                if ($Body.messages[-1].content -notmatch 'LINE-A' -or $Body.messages[-1].content -notmatch 'analyze') { throw 'NO ATTACHMENT' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'analyze' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
            $null -eq $script:genAIPendingAttachment | Should -BeTrue    # consumed
            $script:genAIChatHistory[0].content | Should -Match 'Attached file'
        }
    }
}

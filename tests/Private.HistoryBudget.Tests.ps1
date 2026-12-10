BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIHistoryBudget' {
    BeforeEach {
        $script:SavedEnv = $env:POWERGENAI_HISTORY_TOKENS
        $env:POWERGENAI_HISTORY_TOKENS = $null
        InModuleScope PowerGenAI { $script:genAIProvider = $null }
    }
    AfterEach { $env:POWERGENAI_HISTORY_TOKENS = $script:SavedEnv }

    It 'uses the gateway budget when no provider is active (the default deployment)' {
        InModuleScope PowerGenAI { Get-GenAIHistoryBudget | Should -Be 64000 }
    }
    It 'uses the active provider''s budget: <Name> -> <Expected>' -ForEach @(
        @{ Name = 'stark'; Expected = 64000 }
        @{ Name = 'ollama'; Expected = 12000 }
        @{ Name = 'openwebui'; Expected = 12000 }
    ) {
        InModuleScope PowerGenAI -Parameters @{ Name = $Name; Expected = $Expected } {
            param($Name, $Expected)
            $script:genAIProvider = @{} + (Get-GenAIProviderRegistry)[$Name]
            Get-GenAIHistoryBudget | Should -Be $Expected
        }
    }
    It 'falls back to 12000 for a provider entry with no budget' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            Get-GenAIHistoryBudget | Should -Be 12000
        }
    }
    It 'the environment variable overrides the provider' {
        $env:POWERGENAI_HISTORY_TOKENS = '30000'
        InModuleScope PowerGenAI { Get-GenAIHistoryBudget | Should -Be 30000 }
    }
    It 'ignores an environment value that is <Why>' -ForEach @(
        @{ Why = 'not a number'; Value = 'lots' }
        @{ Why = 'too small to be meant'; Value = '12' }
        @{ Why = 'zero'; Value = '0' }
        @{ Why = 'negative'; Value = '-5' }
        @{ Why = 'absurdly large'; Value = '999999999' }
    ) {
        $env:POWERGENAI_HISTORY_TOKENS = $Value
        InModuleScope PowerGenAI { Get-GenAIHistoryBudget | Should -Be 64000 }
    }
    It 'an explicit request beats the environment and the provider' {
        $env:POWERGENAI_HISTORY_TOKENS = '30000'
        InModuleScope PowerGenAI { Get-GenAIHistoryBudget -Requested 5000 | Should -Be 5000 }
    }
    It 'a zero or negative request means "not specified"' {
        InModuleScope PowerGenAI {
            Get-GenAIHistoryBudget -Requested 0 | Should -Be 64000
            Get-GenAIHistoryBudget -Requested -1 | Should -Be 64000
        }
    }
}

Describe 'Get-GenAIHistoryTrimNotice' {
    BeforeAll {
        $script:Fence = [string]([char]96) * 3
        $script:Chat = @(
            @{ role = 'system'; content = 'standing note' }
            @{ role = 'user'; content = "[Attached file: C:\logs\app.log]`n$($script:Fence)`nboom`n$($script:Fence)`n`nwhat broke?" }
            @{ role = 'assistant'; content = 'a null reference' }
            @{ role = 'user'; content = 'where?' }
            @{ role = 'assistant'; content = 'line 12' }
            @{ role = 'user'; content = 'and the fix?' }
        )
    }
    It 'says nothing when everything was sent' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:Chat } {
            param($C)
            $r = Get-GenAIHistoryTrimNotice -Messages $C -Sent $C -Budget 64000
            $r.Dropped | Should -Be 0
            $r.Text | Should -Be ''
        }
    }
    It 'speaks on the first trimmed turn, with the count and the budget' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:Chat } {
            param($C)
            $r = Get-GenAIHistoryTrimNotice -Messages $C -Sent @($C[0], $C[3], $C[4], $C[5]) -Budget 12000
            $r.Dropped | Should -Be 2
            $r.Text | Should -Match 'the 2 oldest message\(s\) are no longer sent'
            $r.Text | Should -Match '~12000 tokens'
            $r.Text | Should -Match '/compact'
        }
    }
    It 'names an attached file that has just fallen out' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:Chat } {
            param($C)
            $r = Get-GenAIHistoryTrimNotice -Messages $C -Sent @($C[0], $C[3], $C[4], $C[5]) -Budget 12000
            $r.Text | Should -Match ([regex]::Escape('C:\logs\app.log'))
            $r.Text | Should -Match '/attach it again'
        }
    }
    It 'stays quiet on later turns that only drop ordinary messages' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:Chat } {
            param($C)
            $first = Get-GenAIHistoryTrimNotice -Messages $C -Sent @($C[0], $C[3], $C[4], $C[5]) -Budget 12000
            $next = Get-GenAIHistoryTrimNotice -Messages $C -Sent @($C[0], $C[5]) -Budget 12000 -Previous $first
            $next.Dropped | Should -Be 4
            $next.Text | Should -Be ''
        }
    }
    It 'speaks again on a later turn when that turn drops an attachment' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:Fence } {
            param($F)
            $c = @(
                @{ role = 'user'; content = 'hello' }
                @{ role = 'assistant'; content = 'hi' }
                @{ role = 'user'; content = "[Attached file: notes.md]`n$F`nbody`n$F`n`nsummarize" }
                @{ role = 'assistant'; content = 'summary' }
                @{ role = 'user'; content = 'next' }
            )
            $first = Get-GenAIHistoryTrimNotice -Messages $c -Sent @($c[2], $c[3], $c[4]) -Budget 100
            $first.Text | Should -Not -Match 'notes\.md'
            $next = Get-GenAIHistoryTrimNotice -Messages $c -Sent @($c[4]) -Budget 100 -Previous $first
            $next.Text | Should -Match 'notes\.md'
        }
    }
    It 'starts over when the history was replaced (a different first message object)' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:Chat } {
            param($C)
            $first = Get-GenAIHistoryTrimNotice -Messages $C -Sent @($C[0], $C[5]) -Budget 12000
            $other = @(@{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' }, @{ role = 'user'; content = 'c' })
            $r = Get-GenAIHistoryTrimNotice -Messages $other -Sent @($other[2]) -Budget 12000 -Previous $first
            $r.Text | Should -Match 'the 2 oldest'
        }
    }
    It 'does not read an attachment marker that is not at the very start of a message' {
        InModuleScope PowerGenAI {
            $c = @(
                @{ role = 'user'; content = 'the log said [Attached file: fake.txt] somewhere' }
                @{ role = 'assistant'; content = 'ok' }
                @{ role = 'user'; content = 'more' }
            )
            (Get-GenAIHistoryTrimNotice -Messages $c -Sent @($c[2]) -Budget 10).Text | Should -Not -Match 'fake\.txt'
        }
    }
}

Describe 'Limit-GenAIHistory never starts the kept run on an orphaned reply' {
    It 'drops the answer whose question was cut' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = ('a' * 40) }
                @{ role = 'assistant'; content = ('b' * 40) }
                @{ role = 'user'; content = ('c' * 40) }
            )
            # 14 each. Budget 30 keeps c then b; a is cut, which would leave b first.
            $r = @(Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 30)
            (($r | ForEach-Object { ([string]$_.content)[0] }) -join '') | Should -Be 'c'
        }
    }
    It 'keeps a leading reply when nothing in front of it was cut' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'assistant'; content = ('b' * 40) }
                @{ role = 'user'; content = ('c' * 40) }
            )
            @(Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 1000).Count | Should -Be 2
        }
    }
    It 'still keeps the newest message when it is itself a lone reply' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = ('a' * 400) }
                @{ role = 'assistant'; content = ('b' * 400) }
            )
            $r = @(Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 10)
            $r.Count | Should -Be 1
            ([string]$r[0].content)[0] | Should -Be 'b'
        }
    }
    It 'is not fooled by a system message sitting in front of the orphan' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = ('a' * 40) }
                @{ role = 'system'; content = ('s' * 40) }
                @{ role = 'assistant'; content = ('b' * 40) }
                @{ role = 'user'; content = ('c' * 40) }
            )
            # system 14 always kept; budget 44 - 14 = 30 keeps c and b; a is cut.
            $r = @(Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 44)
            (($r | ForEach-Object { ([string]$_.content)[0] }) -join '') | Should -Be 'sc'
        }
    }
}

Describe 'Invoke-GenAIChatTurn uses the resolved history budget' {
    BeforeEach {
        $script:SavedEnv = $env:POWERGENAI_HISTORY_TOKENS
        $env:POWERGENAI_HISTORY_TOKENS = $null
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'test-model'
            $script:genAIStreamEnabled = $false
            $script:genAIShowTokens = $false
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
            $script:genAIPendingAttachment = $null
            $script:genAITuiState = $null
            $script:genAITuiActive = $false
            $script:genAIProvider = $null
            $script:genAIHistoryTrim = $null
            $script:GenAIMemoryIndex = $null
            $script:GenAIRecalledBlock = $null
        }
    }
    AfterEach {
        $env:POWERGENAI_HISTORY_TOKENS = $script:SavedEnv
        InModuleScope PowerGenAI { $script:genAITuiState = $null; $script:genAITuiActive = $false; $script:genAIProvider = $null }
    }

    It 'a follow-up question still carries a 60 KB attachment on the gateway' {
        # The regression this budget exists for: at the old fixed 12000 the second question was
        # sent WITHOUT the file it was about.
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            $script:bodies = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-GenAIRestCall { $script:bodies.Add($Body); New-GatewayResponse -Content 'reply' }
            $script:genAIPendingAttachment = @{ Path = 'big.log'; Content = ('x' * 60000) }
            [void](Invoke-GenAIChatTurn -UserInput 'what is in this file?' -OnLine { param($Text, $Color) })
            [void](Invoke-GenAIChatTurn -UserInput 'and the second half?' -OnLine { param($Text, $Color) })
            $second = @($script:bodies[1].messages | Where-Object { $_.role -ne 'system' })
            $second.Count | Should -Be 3
            [string]$second[0].content | Should -Match '^\[Attached file: big\.log\]'
        }
    }
    It 'a small local-provider budget still trims, and the TUI is told the file went' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            $script:bodies = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-GenAIRestCall { $script:bodies.Add($Body); New-GatewayResponse -Content 'reply' }
            $script:notes = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:notes.Add([string]$Text) }
            $script:genAIProvider = @{} + (Get-GenAIProviderRegistry).ollama
            $script:genAITuiActive = $true
            $script:genAITuiState = @{ Lines = @() }
            $script:genAIPendingAttachment = @{ Path = 'big.log'; Content = ('x' * 60000) }
            [void](Invoke-GenAIChatTurn -UserInput 'what is in this file?' -OnLine { param($Text, $Color) })
            @($script:notes | Where-Object { $_ -match 'no longer sent' }).Count | Should -Be 0
            [void](Invoke-GenAIChatTurn -UserInput 'and the second half?' -OnLine { param($Text, $Color) })
            @($script:bodies[1].messages | Where-Object { $_.role -ne 'system' }).Count | Should -Be 1
            $said = @($script:notes | Where-Object { $_ -match 'no longer sent' })
            $said.Count | Should -Be 1
            $said[0] | Should -Match 'big\.log'
            # third turn: nothing newly lost that matters, so no second notice
            [void](Invoke-GenAIChatTurn -UserInput 'thanks' -OnLine { param($Text, $Color) })
            @($script:notes | Where-Object { $_ -match 'no longer sent' }).Count | Should -Be 1
        }
    }
    It 'headless stays silent about a trim (its output is a contract)' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'reply' }
            Mock Write-GenAIOutput { }
            $script:genAIChatHistory = @(@{ role = 'user'; content = ('a' * 9000) }, @{ role = 'assistant'; content = ('b' * 9000) })
            $script:lines = [System.Collections.Generic.List[string]]::new()
            [void](Invoke-GenAIChatTurn -UserInput 'next' -MaxHistoryTokens 1000 -OnLine { param($Text, $Color) $script:lines.Add([string]$Text) })
            Should -Invoke Write-GenAIOutput -Times 0 -Exactly
            @($script:lines | Where-Object { $_ -match 'no longer sent' }).Count | Should -Be 0
            $script:genAIHistoryTrim.Dropped | Should -Be 2
        }
    }
    It 'an explicit -MaxHistoryTokens still wins' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            $script:bodies = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-GenAIRestCall { $script:bodies.Add($Body); New-GatewayResponse -Content 'reply' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = ('a' * 9000) }, @{ role = 'assistant'; content = ('b' * 9000) })
            [void](Invoke-GenAIChatTurn -UserInput 'next' -MaxHistoryTokens 1000 -OnLine { param($Text, $Color) })
            @($script:bodies[0].messages | Where-Object { $_.role -ne 'system' }).Count | Should -Be 1
        }
    }
}

Describe '/context reports against the budget the trim uses' {
    BeforeEach {
        $script:SavedEnv = $env:POWERGENAI_HISTORY_TOKENS
        $env:POWERGENAI_HISTORY_TOKENS = $null
    }
    AfterEach {
        $env:POWERGENAI_HISTORY_TOKENS = $script:SavedEnv
        InModuleScope PowerGenAI { $script:genAIHistoryBudgetOverride = 0; $script:genAIProvider = $null }
    }
    It 'shows <Expected> when <Case>' -ForEach @(
        @{ Case = 'nothing is set (gateway)'; Override = 0; Env = $null; Expected = 64000 }
        @{ Case = 'the session was started with -MaxHistoryTokens 20000'; Override = 20000; Env = $null; Expected = 20000 }
        @{ Case = 'POWERGENAI_HISTORY_TOKENS is 30000'; Override = 0; Env = '30000'; Expected = 30000 }
    ) {
        $env:POWERGENAI_HISTORY_TOKENS = $Env
        InModuleScope PowerGenAI -Parameters @{ Override = $Override; Expected = $Expected } {
            param($Override, $Expected)
            $script:genAIProvider = $null
            $script:genAIHistoryBudgetOverride = $Override
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' })
            $script:out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:out.Add([string]$Object) }
            Set-GenAIContext
            ($script:out -join "`n") | Should -Match "/ $Expected tokens"
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Recall on the turn path' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'pester-pin'; Type = 'project'; Description = 'suite needs five'; Triggers = @('pester'); Body = 'pin to Pester 5'; Source = 'human' }
            )
            $script:GenAIRecalledBlock = ''
            $script:GenAIRecalledNames = @()
            $script:genAIRecallForced = @()
            $script:genAIChatHistory = @()
            $script:genAITuiActive = $false
        }
    }
    It 'computes the recall block from the user input before the prompt is composed' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            $script:GenAIRecalledBlock | Should -Match 'pin to Pester 5'
        }
    }
    It 'scores the previous assistant reply at half weight' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'earlier' }
                @{ role = 'assistant'; content = 'you should check pester' }
            )
            # 'pester' only in the assistant reply scores 3 - below the threshold of 6.
            Invoke-GenAIChatTurn -UserInput 'and now what' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            $script:GenAIRecalledBlock | Should -Be ''
        }
    }
    It 'prints a dim notice naming what was recalled when the TUI is live' {
        InModuleScope PowerGenAI {
            $script:genAITuiActive = $true
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $said.Add([string]$Text) }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            ($said -join "`n") | Should -Match 'Recalled:.*pester-pin'
        }
    }
    It 'prints no notice when nothing was recalled even with the TUI live' {
        InModuleScope PowerGenAI {
            $script:genAITuiActive = $true
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $said.Add([string]$Text) }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            Invoke-GenAIChatTurn -UserInput 'kubernetes helm charts' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            ($said -join "`n") | Should -Not -Match 'Recalled:'
        }
    }
    It 'recalls silently when the TUI is not live, the headless guarantee' {
        InModuleScope PowerGenAI {
            $script:genAITuiActive = $false
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $said.Add([string]$Text) }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            $script:GenAIRecalledBlock | Should -Match 'pin to Pester 5'
            ($said -join "`n") | Should -Not -Match 'Recalled:'
        }
    }
    It 'reaches the claude provider, which composes its own system prompt' {
        # This is the hazard the spec calls out: there are TWO system-prompt call sites on the turn
        # path. Because the block is module state rather than a parameter, the claude path picks it up
        # without knowing recall exists. Invoke-GenAIClaudeTurn writes the composed prompt to a temp
        # file and passes --system-prompt-file, so capture that path inside the mocked CLI invoker and
        # read it. If anyone converts recall back to a parameter, this test fails.
        InModuleScope PowerGenAI {
            $script:GenAIRecalledBlock = 'RECALL-VISIBLE-TO-CLAUDE'
            $script:genAIChatHistory = @()
            $script:genAIClaudeSessionId = $null
            $script:seenSystemText = ''
            Mock Invoke-GenAIClaudeCliProcess {
                param($ArgumentList, $StdinText)
                $a = @($ArgumentList)
                $i = [array]::IndexOf($a, '--system-prompt-file')
                if ($i -ge 0 -and ($i + 1) -lt $a.Count) {
                    $script:seenSystemText = [System.IO.File]::ReadAllText([string]$a[$i + 1])
                }
                @{ ExitCode = 0; Result = 'ok'; SessionId = 's1'; Usage = $null; IsError = $false }
            }
            Invoke-GenAIClaudeTurn -UserInput 'anything at all' | Out-Null
            $script:seenSystemText | Should -Match 'RECALL-VISIBLE-TO-CLAUDE'
        }
    }
}

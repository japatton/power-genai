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
            $script:genAITuiState = $null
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
    It 'sends the recalled fact in the outbound system message on the streaming path (the default)' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $true
            $script:capturedStreamBody = $null
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIStreamCall {
                $script:capturedStreamBody = $Body
                'ok'
            }
            Mock Invoke-GenAIRestCall { throw 'buffered path must not be used when streaming succeeds' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            $script:capturedStreamBody | Should -Not -BeNullOrEmpty
            $sysMsg = @($script:capturedStreamBody.messages) | Where-Object { $_.role -eq 'system' }
            ($sysMsg | ForEach-Object { $_.content }) -join "`n" | Should -Match 'pin to Pester 5'
        }
    }
    It 'sends the recalled fact in the outbound system message on the buffered path' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:capturedRestBody = $null
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIStreamCall { throw 'streaming disabled - must not be used' }
            Mock Invoke-GenAIRestCall {
                $script:capturedRestBody = $Body
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            $script:capturedRestBody | Should -Not -BeNullOrEmpty
            $sysMsg = @($script:capturedRestBody.messages) | Where-Object { $_.role -eq 'system' }
            ($sysMsg | ForEach-Object { $_.content }) -join "`n" | Should -Match 'pin to Pester 5'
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
    It 'does not let a staged attachment trigger a recall by itself' {
        # $effectiveInput has the /attach payload (up to 200KB) prepended, and a 200KB file yields
        # ~470 distinct tokens - scoring it at full USER weight would select nearly any fact whose
        # trigger appears anywhere in the file, making recall least precise when the prompt is
        # largest. Recall is scored against the TYPED message only; /recall is the escape hatch for a
        # fact relevant to attached content. The attachment must still reach the model in the message.
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:capturedBody = $null
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIStreamCall { throw 'streaming disabled - must not be used' }
            Mock Invoke-GenAIRestCall {
                $script:capturedBody = $Body
                New-GatewayResponse -Content 'ok'
            }
            $script:genAIPendingAttachment = @{ Path = 'suite.log'; Content = 'a pester failure trace' }
            Invoke-GenAIChatTurn -UserInput 'what is in this file' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            $script:GenAIRecalledBlock | Should -Be ''            # the file's 'pester' did NOT recall
            @($script:GenAIRecalledNames).Count | Should -Be 0
            # ...and the attachment still went to the model, only the scorer ignored it.
            $userMsg = @(@($script:capturedBody.messages) | Where-Object { $_.role -eq 'user' })[-1]
            [string]$userMsg.content | Should -Match 'a pester failure trace'
            $script:genAIPendingAttachment = $null
        }
    }
    It 'still recalls from the typed words when an attachment is staged' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIStreamCall { throw 'streaming disabled - must not be used' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            $script:genAIPendingAttachment = @{ Path = 'notes.txt'; Content = 'nothing relevant here' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -OnLine { param($Text, $Color) } 6>$null | Out-Null
            $script:GenAIRecalledBlock | Should -Match 'pin to Pester 5'
            $script:genAIPendingAttachment = $null
        }
    }
    It 'prints a dim notice naming what was recalled when the TUI is live' {
        InModuleScope PowerGenAI {
            $script:genAITuiActive = $true
            $script:genAITuiState = @{ Fake = $true }   # Write-GenAIOutput is mocked - never dereferenced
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
            $script:genAITuiState = @{ Fake = $true }   # Write-GenAIOutput is mocked - never dereferenced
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
    It 'suppresses the notice when genAITuiActive and genAITuiState are decoupled' {
        # Regression for the 'notice-dim' crash: Write-GenAIOutput's own non-TUI fallback is
        # `Write-Host -ForegroundColor $Color`, which throws on a semantic role name instead of a real
        # ConsoleColor. The gate must match Write-GenAIOutput's compound condition (genAITuiActive AND
        # genAITuiState), not just genAITuiActive alone, or a decoupled state fires straight into that
        # crash.
        InModuleScope PowerGenAI {
            $script:genAITuiActive = $true
            $script:genAITuiState = $null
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

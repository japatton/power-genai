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
            $script:genAILastTurnInterrupted = $false
            $script:genAIStreamInterrupted = $false
            $script:genAITuiState = $null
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
    # --- Transient gateway failures: one bounded, announced retry -------------------------------
    It 'retries ONCE after a <Code>, waits, announces it, and commits the reply' -ForEach @(
        @{ Code = 429; RetryAfter = '7'; Wait = 7 }
        @{ Code = 429; RetryAfter = $null; Wait = 2 }
        @{ Code = 502; RetryAfter = $null; Wait = 2 }
        @{ Code = 503; RetryAfter = $null; Wait = 2 }
    ) {
        InModuleScope PowerGenAI -Parameters @{ Code = $Code; RetryAfter = $RetryAfter; Wait = $Wait } {
            param($Code, $RetryAfter, $Wait)
            $script:genAIStreamEnabled = $false
            $script:rtCalls = 0
            $script:rtCode = $Code; $script:rtRetryAfter = $RetryAfter
            Mock Start-Sleep { }
            Mock Invoke-GenAIRestCall {
                $script:rtCalls++
                if ($script:rtCalls -eq 1) {
                    $hdrs = @{}
                    if ($script:rtRetryAfter) { $hdrs['Retry-After'] = $script:rtRetryAfter }
                    $resp = [pscustomobject]@{ StatusCode = $script:rtCode; Headers = $hdrs }
                    throw ([System.Exception]::new("status $($script:rtCode)") | Add-Member -NotePropertyName Response -NotePropertyValue $resp -PassThru)
                }
                New-GatewayResponse -Content 'second time lucky'
            }
            $script:rtLines = [System.Collections.Generic.List[string]]::new()
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:rtLines.Add("$Color|$Text") }
            $r | Should -Be 'second time lucky'
            Should -Invoke Invoke-GenAIRestCall -Times 2 -Exactly
            Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq $Wait }
            @($script:rtLines | Where-Object { $_ -match "^DarkGray\|Gateway busy \($Code\) - retrying once in ${Wait}s" }).Count | Should -Be 1
            @($script:rtLines | Where-Object { $_ -match '^Red\|' }).Count | Should -Be 0 -Because 'a turn that succeeded on retry reported no error'
            $script:genAIChatHistory.Count | Should -Be 2
        }
    }

    It 'gives up after the single retry and reports the error' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Start-Sleep { }
            Mock Invoke-GenAIRestCall {
                $resp = [pscustomobject]@{ StatusCode = 429; Headers = @{} }
                throw ([System.Exception]::new('status 429') | Add-Member -NotePropertyName Response -NotePropertyValue $resp -PassThru)
            }
            $script:rtLines = [System.Collections.Generic.List[string]]::new()
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:rtLines.Add("$Color|$Text") }
            $r | Should -BeNullOrEmpty
            Should -Invoke Invoke-GenAIRestCall -Times 2 -Exactly -Because 'the retry is bounded at one'
            @($script:rtLines | Where-Object { $_ -match '^Red\|Gateway error: rate limited \(429\)' }).Count | Should -Be 1
            $script:genAIChatHistory.Count | Should -Be 0
        }
    }

    It 'does NOT retry a <Code> - waiting cannot fix it' -ForEach @(@{ Code = 400 }, @{ Code = 401 }, @{ Code = 403 }, @{ Code = 404 }) {
        InModuleScope PowerGenAI -Parameters @{ Code = $Code } {
            param($Code)
            $script:genAIStreamEnabled = $false
            $script:rtCode = $Code
            Mock Start-Sleep { }
            Mock Invoke-GenAIRestCall {
                $resp = [pscustomobject]@{ StatusCode = $script:rtCode; Headers = @{} }
                throw ([System.Exception]::new("status $($script:rtCode)") | Add-Member -NotePropertyName Response -NotePropertyValue $resp -PassThru)
            }
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $r | Should -BeNullOrEmpty
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            Should -Invoke Start-Sleep -Times 0 -Exactly
        }
    }

    It 'does not retry a plain transport failure with no status' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Start-Sleep { }
            Mock Invoke-GenAIRestCall { throw 'connection reset' }
            $null = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            Should -Invoke Start-Sleep -Times 0 -Exactly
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
    It 'prepends the system prompt as the first outbound message, base first and the standing prompt last' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIActiveRole = @{ Name = 'r'; System = 'be terse' }
            Mock Invoke-GenAIRestCall {
                $sys = [string]$Body.messages[0].content
                if ($Body.messages[0].role -ne 'system') { throw 'NO SYSTEM' }
                if (-not $sys.StartsWith('You are the assistant in PowerGenAI')) { throw 'BASE NOT FIRST' }
                if (-not $sys.EndsWith("`n`nbe terse")) { throw 'STANDING NOT LAST' }
                if (@($Body.messages | Where-Object { $_.role -eq 'system' }).Count -ne 1) { throw 'MORE THAN ONE SYSTEM' }
                New-GatewayResponse -Content 'ok'
            }
            Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
            $script:genAIChatHistory[0].role | Should -Be 'user'   # standing system never enters history
        }
    }
    It 'sends the base prompt alone when neither role nor context is set' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            Mock Invoke-GenAIRestCall {
                if ($Body.messages[0].role -ne 'system') { throw 'NO BASE PROMPT' }
                if ([string]$Body.messages[0].content -ne (Get-GenAIBasePrompt)) { throw 'NOT JUST THE BASE' }
                if ($Body.messages[1].role -ne 'user') { throw 'USER TURN NOT SECOND' }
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
    It 'requeues a forced /recall name on a failed turn and consumes it on the next success (retry-safe, like /attach)' {
        # Update-GenAIRecallBlock consumes $script:genAIRecallForced unconditionally at the START of
        # every turn (Task 6), before success/failure is known - unlike $script:genAIPendingAttachment,
        # which stays set until a commit. Invoke-GenAIChatTurn snapshots the forced list first and
        # requeues it on any exit that does not commit to history, so a failed turn can be retried
        # with the same forced name still queued.
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIRecallForced = @('pester-pin')
            Mock Invoke-GenAIRestCall { throw 'down' }
            [void](Invoke-GenAIChatTurn -UserInput 'why does pester fail' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) })
            @($script:genAIRecallForced) | Should -Contain 'pester-pin'   # kept for retry, like the attachment

            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Should -Be 'ok'
            @($script:genAIRecallForced).Count | Should -Be 0                 # consumed on success
        }
    }
    It 'requeues a forced /recall name when choices is present but message.content is null (missed fallthrough branch)' {
        # $response.choices present but message.content $null does NOT hit either explicit "return
        # $null" branch (the catch, or the "no usable response" else) - it falls through with
        # $aiText still $null, commits nothing, and returns $null. That fallthrough was the one exit
        # path the original requeue fix missed. New-GatewayResponse's -Content is [string]-typed, so
        # passing $null through it silently coerces to '' (a truthy, non-null aiText) rather than
        # reproducing this case - build the response object directly instead.
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIRecallForced = @('pester-pin')
            Mock Invoke-GenAIRestCall {
                [pscustomobject]@{ choices = @([pscustomobject]@{ message = [pscustomobject]@{ content = $null } }) }
            }
            $r = Invoke-GenAIChatTurn -UserInput 'why does pester fail' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $null -eq $r | Should -BeTrue
            $script:genAIChatHistory.Count | Should -Be 0
            @($script:genAIRecallForced) | Should -Contain 'pester-pin'   # requeued, not lost
        }
    }
    It 'does NOT requeue a forced name on an interrupt that keeps a non-empty partial (it committed)' {
        # The opposite-bug direction. Complete-GenAIInterruptedTurn COMMITS a non-empty partial to
        # history and settles the attachment exactly like a success, so the forced name must be spent
        # too. Requeueing here would silently re-inject the fact into the NEXT turn as well.
        InModuleScope PowerGenAI {
            $script:genAIRecallForced = @('pester-pin')
            Mock Invoke-GenAIStreamCall {
                & $OnChunk 'partial reply'
                $script:genAIStreamInterrupted = $true
                'partial reply'
            }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } |
                Should -Be 'partial reply'
            $script:genAIChatHistory.Count | Should -Be 2                  # it committed
            @($script:genAIRecallForced).Count | Should -Be 0              # ...so the name is spent
        }
    }
    It 'requeues a forced name on an interrupt with an empty partial (nothing committed)' {
        InModuleScope PowerGenAI {
            $script:genAIRecallForced = @('pester-pin')
            Mock Invoke-GenAIStreamCall {
                $script:genAIStreamInterrupted = $true
                ''
            }
            $r = Invoke-GenAIChatTurn -UserInput 'why does pester fail' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $null -eq $r | Should -BeTrue
            $script:genAIChatHistory.Count | Should -Be 0                  # nothing committed
            @($script:genAIRecallForced) | Should -Contain 'pester-pin'
        }
    }
    It 'requeues a forced name when the gateway returns no usable response' {
        InModuleScope PowerGenAI {
            $script:genAIStreamEnabled = $false
            $script:genAIRecallForced = @('pester-pin')
            Mock Invoke-GenAIRestCall { [pscustomobject]@{ choices = $null } }
            $r = Invoke-GenAIChatTurn -UserInput 'why does pester fail' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $null -eq $r | Should -BeTrue
            $script:genAIChatHistory.Count | Should -Be 0
            @($script:genAIRecallForced) | Should -Contain 'pester-pin'
        }
    }
    It 'requeues a forced name when a cli provider turn throws' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $script:genAIStreamEnabled = $false
            try {
                $script:genAIRecallForced = @('pester-pin')
                Mock Invoke-GenAIClaudeTurn { throw 'cli down' }
                $r = Invoke-GenAIChatTurn -UserInput 'why does pester fail' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
                $null -eq $r | Should -BeTrue
                $script:genAIChatHistory.Count | Should -Be 0
                @($script:genAIRecallForced) | Should -Contain 'pester-pin'
            } finally { $script:genAIProvider = $null; $script:genAIStreamEnabled = $true }
        }
    }

    # --- Esc interrupt (Task 3) ---------------------------------------------------------------
    It 'http interrupt: keeps the partial, commits the marker, no buffered fallback, flag set' {
        InModuleScope PowerGenAI {
            # Real contract: Invoke-GenAIStreamCall returns the partial STRING and signals via the
            # side channel $script:genAIStreamInterrupted (NOT the return value).
            Mock Invoke-GenAIStreamCall {
                & $OnChunk 'partial reply'
                $script:genAIStreamInterrupted = $true
                'partial reply'
            }
            Mock Invoke-GenAIRestCall { }
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $r | Should -Be 'partial reply'
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIChatHistory[0].role | Should -Be 'user'
            $script:genAIChatHistory[1].content | Should -BeLike 'partial reply*'
            $script:genAIChatHistory[1].content | Should -Match '\[reply interrupted by user\]$'
            $script:genAILastTurnInterrupted | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly   # NO false buffered fallback
        }
    }
    It 'http interrupt with an empty partial: commits nothing and returns null (flag still set)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIStreamCall {
                $script:genAIStreamInterrupted = $true
                ''
            }
            Mock Invoke-GenAIRestCall { }
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $null -eq $r | Should -BeTrue
            $script:genAIChatHistory.Count | Should -Be 0
            $script:genAILastTurnInterrupted | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }
    It 'a real stream THROW still falls back to buffered even with a stale interrupt side channel' {
        InModuleScope PowerGenAI {
            # Regression guard: a stale $true from a prior turn must NOT masquerade as an interrupt
            # when the stream genuinely throws - the turn must reset it and take the buffered path.
            $script:genAIStreamInterrupted = $true
            Mock Invoke-GenAIStreamCall { throw 'no stream' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'buffered line' }
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
            $r | Should -Be 'buffered line'
            $script:genAILastTurnInterrupted | Should -BeFalse
            $script:genAIChatHistory.Count | Should -Be 2
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
        }
    }
    It 'the interrupted flag resets across turns (interrupted then normal)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIStreamCall {
                & $OnChunk 'part'
                $script:genAIStreamInterrupted = $true
                'part'
            }
            Invoke-GenAIChatTurn -UserInput 'one' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Out-Null
            $script:genAILastTurnInterrupted | Should -BeTrue
            Mock Invoke-GenAIStreamCall {
                & $OnChunk 'full reply'
                $script:genAIStreamInterrupted = $false
                'full reply'
            }
            Invoke-GenAIChatTurn -UserInput 'two' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) } | Out-Null
            $script:genAILastTurnInterrupted | Should -BeFalse
        }
    }
    It 'cli interrupt: keeps the partial, commits the marker, no buffered fallback, flag set' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $script:genAIStreamEnabled = $true
            $script:genAIClaudeSessionId = $null
            try {
                # Claude signals interrupt via the runProc hashtable Interrupted=$true (killed child
                # exits non-zero); Invoke-GenAIClaudeTurn must NOT throw or retry, and NOT buffer.
                Mock Invoke-GenAIClaudeStreamProcess {
                    & $OnChunk 'partial'
                    @{ ExitCode = 1; FullText = 'partial'; SessionId = $null; Usage = $null; IsError = $false; Interrupted = $true }
                }
                Mock Invoke-GenAIClaudeCliProcess { throw 'should not buffer' }
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
                $r | Should -Be 'partial'
                $script:genAIChatHistory.Count | Should -Be 2
                $script:genAIChatHistory[1].content | Should -Match '\[reply interrupted by user\]$'
                $script:genAILastTurnInterrupted | Should -BeTrue
                Should -Invoke Invoke-GenAIClaudeStreamProcess -Times 1 -Exactly   # NO retry
                Should -Invoke Invoke-GenAIClaudeCliProcess -Times 0 -Exactly      # NO buffered fallback
            } finally { $script:genAIProvider = $null; $script:genAIStreamEnabled = $true; $script:genAIClaudeSessionId = $null }
        }
    }
}

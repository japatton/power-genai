BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origClaudeModelEnv = $env:POWERGENAI_CLAUDE_MODEL
}
AfterAll {
    if ($null -eq $script:origClaudeModelEnv) {
        Remove-Item Env:\POWERGENAI_CLAUDE_MODEL -ErrorAction SilentlyContinue
    } else {
        $env:POWERGENAI_CLAUDE_MODEL = $script:origClaudeModelEnv
    }
}

Describe 'Invoke-GenAIClaudeTurn' {
    BeforeEach {
        Remove-Item Env:\POWERGENAI_CLAUDE_MODEL -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            $script:genAILastUsage = $null
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
            $script:okJson = @{
                type = 'result'; is_error = $false; result = 'Hello from Claude'
                session_id = 'sess-123'
                usage = @{ input_tokens = 100; output_tokens = 20 }
                total_cost_usd = 0.01
            } | ConvertTo-Json -Depth 5
        }
    }
    It 'first turn: safety flags, json output, no resume, stdin carries the flattened history' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'earlier question' },
                @{ role = 'assistant'; content = 'earlier answer' }
            )
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            $r = Invoke-GenAIClaudeTurn -UserInput 'new question'
            $r | Should -Be 'Hello from Claude'
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                ($ArgumentList -contains '-p') -and
                ($ArgumentList -contains '--output-format') -and ($ArgumentList -contains 'json') -and
                ($ArgumentList -contains '--tools') -and
                ($ArgumentList -contains '--disallowedTools') -and ($ArgumentList -contains 'mcp__*') -and
                ($ArgumentList -contains '--safe-mode') -and
                (-not ($ArgumentList -contains '--resume')) -and
                ($ArgumentList -contains '--model') -and ($ArgumentList -contains 'sonnet') -and
                ($StdinText -match 'earlier question') -and ($StdinText -match 'new question')
            }
        }
    }
    It 'stores the session id and resumes on the next turn with bare input' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            [void](Invoke-GenAIClaudeTurn -UserInput 'first')
            $script:genAIClaudeSessionId | Should -Be 'sess-123'
            [void](Invoke-GenAIClaudeTurn -UserInput 'second')
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                ($ArgumentList -contains '--resume') -and ($ArgumentList -contains 'sess-123') -and
                ($StdinText -eq 'second')
            }
        }
    }
    It 'maps usage into the OpenAI shape' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            [void](Invoke-GenAIClaudeTurn -UserInput 'q')
            $script:genAILastUsage.prompt_tokens | Should -Be 100
            $script:genAILastUsage.completion_tokens | Should -Be 20
            $script:genAILastUsage.total_tokens | Should -Be 120
        }
    }
    It 'a failed resume resets the session and retries once with flattened history' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = 'stale-sess'
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'old' }, @{ role = 'assistant'; content = 'reply' })
            $script:callN = 0
            Mock Invoke-GenAIClaudeCliProcess {
                $script:callN++
                if ($script:callN -eq 1) { @{ ExitCode = 1; StdOut = '' } }
                else { @{ ExitCode = 0; StdOut = $script:okJson } }
            }
            $r = Invoke-GenAIClaudeTurn -UserInput 'q'
            $r | Should -Be 'Hello from Claude'
            $script:callN | Should -Be 2
            $script:genAIClaudeSessionId | Should -Be 'sess-123'
        }
    }
    It 'throws on is_error with the result text' {
        InModuleScope PowerGenAI {
            $err = @{ type = 'result'; is_error = $true; result = 'overloaded'; session_id = 's' } | ConvertTo-Json
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $err } }
            { Invoke-GenAIClaudeTurn -UserInput 'q' } | Should -Throw '*overloaded*'
        }
    }
    It 'a non-zero exit surfaces the CLI-reported error detail from stdout' {
        InModuleScope PowerGenAI {
            $errJson = @{ type = 'result'; is_error = $true; result = "You've reached your Fable 5 limit." } | ConvertTo-Json
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 1; StdOut = $errJson } }
            { Invoke-GenAIClaudeTurn -UserInput 'q' } | Should -Throw '*Fable 5 limit*'
        }
    }
    It 'a non-zero exit with no parseable stdout still throws with the exit code' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 2; StdOut = '' } }
            { Invoke-GenAIClaudeTurn -UserInput 'q' } | Should -Throw '*failed: exit 2*'
        }
    }
    It 'defaults --model to sonnet for a non-claude model id' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'gemini-3.1-pro-preview'
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            [void](Invoke-GenAIClaudeTurn -UserInput 'q')
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                ($ArgumentList -contains '--model') -and ($ArgumentList -contains 'sonnet')
            }
        }
    }
    It 'includes the standing system prompt in the first-turn flatten' {
        InModuleScope PowerGenAI {
            $script:genAIActiveRole = @{ Name = 'r'; System = 'be terse' }
            try {
                Mock Invoke-GenAIClaudeCliProcess {
                    # system prompt travels via --system-prompt-file, NOT inline [system] tag
                    $ArgumentList -contains '--system-prompt-file' | Should -BeTrue
                    $StdinText -match '\[system\]'                 | Should -BeFalse
                    # the temp file must contain the system text
                    $sysFileIdx = [array]::IndexOf([object[]]$ArgumentList, '--system-prompt-file')
                    $sysFilePath = $ArgumentList[$sysFileIdx + 1]
                    (Get-Content $sysFilePath -Raw) -match 'be terse' | Should -BeTrue
                    @{ ExitCode = 0; StdOut = $script:okJson }
                }
                [void](Invoke-GenAIClaudeTurn -UserInput 'q')
                Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly
            } finally { $script:genAIActiveRole = $null }
        }
    }

    It 'resumed turns do not get --system-prompt-file' {
        InModuleScope PowerGenAI {
            $script:genAIActiveRole = @{ Name = 'r'; System = 'be terse' }
            $script:genAIClaudeSessionId = 'sess-existing'
            try {
                Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
                [void](Invoke-GenAIClaudeTurn -UserInput 'resumed question')
                Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                    ($ArgumentList -contains '--resume') -and
                    ($ArgumentList -contains 'sess-existing') -and
                    (-not ($ArgumentList -contains '--system-prompt-file'))
                }
            } finally {
                $script:genAIActiveRole = $null
                $script:genAIClaudeSessionId = $null
            }
        }
    }
    It 'streams via stream-json with the safety flags and fires OnChunk' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            Mock Invoke-GenAIClaudeStreamProcess {
                & $OnChunk 'Hel'; & $OnChunk 'lo'
                @{ ExitCode = 0; FullText = 'Hello'; SessionId = 'sess-s'; Usage = @{ prompt_tokens = 5; completion_tokens = 2; total_tokens = 7 }; IsError = $false }
            }
            $script:got = ''
            $r = Invoke-GenAIClaudeTurn -UserInput 'hi' -OnChunk { param($t) $script:got += $t }
            $r | Should -Be 'Hello'
            $script:got | Should -Be 'Hello'
            $script:genAIClaudeSessionId | Should -Be 'sess-s'
            $script:genAILastUsage.total_tokens | Should -Be 7
            Should -Invoke Invoke-GenAIClaudeStreamProcess -Times 1 -Exactly -ParameterFilter {
                ($ArgumentList -contains 'stream-json') -and
                ($ArgumentList -contains '--tools') -and ($ArgumentList -contains '') -and ($ArgumentList -contains '--disallowedTools') -and
                ($ArgumentList -contains 'mcp__*') -and ($ArgumentList -contains '--safe-mode') -and
                (-not ($ArgumentList -contains '--resume'))
            }
        }
    }
    It 'a failed resume stream resets the session and retries fresh' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = 'stale'
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'old' }, @{ role = 'assistant'; content = 'a' })
            $script:genAIActiveModel = 'sonnet'
            $script:n = 0
            Mock Invoke-GenAIClaudeStreamProcess {
                $script:n++
                if ($script:n -eq 1) { @{ ExitCode = 1; FullText = ''; SessionId = $null; Usage = $null; IsError = $false } }
                else { @{ ExitCode = 0; FullText = 'recovered'; SessionId = 'sess-new'; Usage = $null; IsError = $false } }
            }
            $r = Invoke-GenAIClaudeTurn -UserInput 'q' -OnChunk { param($t) }
            $r | Should -Be 'recovered'
            $script:n | Should -Be 2
            $script:genAIClaudeSessionId | Should -Be 'sess-new'
        }
    }
    It 'buffered behavior is unchanged when no OnChunk is given' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            $ok = @{ type = 'result'; is_error = $false; result = 'buffered'; session_id = 'b'; usage = @{ input_tokens = 1; output_tokens = 1 } } | ConvertTo-Json -Compress
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $ok } }
            Mock Invoke-GenAIClaudeStreamProcess { throw 'should not stream' }
            (Invoke-GenAIClaudeTurn -UserInput 'hi') | Should -Be 'buffered'
            Should -Invoke Invoke-GenAIClaudeStreamProcess -Times 0 -Exactly
            Should -Invoke Invoke-GenAIClaudeCliProcess -ParameterFilter { $ArgumentList -contains 'json' }
        }
    }

    # --- Esc interrupt (Task 3) ---------------------------------------------------------------
    It 'a stream interrupt on a fresh turn returns the partial without throwing and signals the side channel' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            $script:genAIStreamInterrupted = $false
            # Killed child exits non-zero but Interrupted=$true must bypass the exit-code throw.
            Mock Invoke-GenAIClaudeStreamProcess {
                & $OnChunk 'partial'
                @{ ExitCode = 1; FullText = 'partial'; SessionId = $null; Usage = $null; IsError = $false; Interrupted = $true }
            }
            # A direct call (not wrapped): a throw here would fail the test - so this also proves the
            # killed child's non-zero exit does NOT surface as the exit-code throw.
            $r = Invoke-GenAIClaudeTurn -UserInput 'q' -OnChunk { param($t) }
            $r | Should -Be 'partial'
            $script:genAIStreamInterrupted | Should -BeTrue
        }
    }
    It 'an interrupted resume stream does NOT trigger the stale-session retry' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = 'sess-x'
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'old' }, @{ role = 'assistant'; content = 'a' })
            $script:genAIActiveModel = 'sonnet'
            $script:genAIStreamInterrupted = $false
            $script:n = 0
            # ExitCode=1 would normally reset the session and retry fresh; Interrupted=$true must veto that.
            Mock Invoke-GenAIClaudeStreamProcess {
                $script:n++
                @{ ExitCode = 1; FullText = 'part'; SessionId = $null; Usage = $null; IsError = $false; Interrupted = $true }
            }
            $r = Invoke-GenAIClaudeTurn -UserInput 'q' -OnChunk { param($t) }
            $r | Should -Be 'part'
            $script:n | Should -Be 1                       # retry bypassed
            $script:genAIStreamInterrupted | Should -BeTrue
        }
    }
    It 'a NON-interrupt non-zero stream exit still throws (interrupt guard is scoped to Interrupted only)' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            $script:genAIStreamInterrupted = $false
            Mock Invoke-GenAIClaudeStreamProcess {
                @{ ExitCode = 2; FullText = ''; SessionId = $null; Usage = $null; IsError = $false; Interrupted = $false }
            }
            { Invoke-GenAIClaudeTurn -UserInput 'q' -OnChunk { param($t) } } | Should -Throw '*failed: exit 2*'
            $script:genAIStreamInterrupted | Should -BeFalse
        }
    }
}

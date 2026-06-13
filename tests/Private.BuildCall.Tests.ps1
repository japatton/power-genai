BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIBuildCall' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIProvider = $null
        }
    }
    AfterEach {
        InModuleScope PowerGenAI {
            $script:genAIProvider = $null
        }
    }

    It 'http providers build through the gateway with temperature and max_tokens' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'system'; content = 'be helpful' },
                @{ role = 'user';   content = 'build me something' }
            )
            Mock Invoke-GenAIRestCall {
                $Body.temperature | Should -Be 0.2
                $Body.max_tokens  | Should -Be 4000
                New-GatewayResponse -Content 'GEN'
            }
            $result = Invoke-GenAIBuildCall -Messages $msgs -Model 'test-model' -Temperature 0.2 -MaxTokens 4000
            $result | Should -Be 'GEN'
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
        }
    }

    It 'cli provider builds through a stateless claude one-shot' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $msgs = @(
                @{ role = 'system'; content = 'you are helpful' },
                @{ role = 'user';   content = 'build something' }
            )
            $okJson = @{ type = 'result'; is_error = $false; result = 'GEN' } | ConvertTo-Json -Depth 3
            Mock Invoke-GenAIClaudeCliProcess {
                # -p and json output format must be present
                $ArgumentList -contains '-p'                       | Should -BeTrue
                $ArgumentList -contains '--output-format'          | Should -BeTrue
                $ArgumentList -contains 'json'                     | Should -BeTrue
                # --no-session-persistence must be present
                $ArgumentList -contains '--no-session-persistence' | Should -BeTrue
                # --resume must NOT be present (stateless)
                $ArgumentList -contains '--resume'                 | Should -BeFalse
                # safety flags must be present
                $ArgumentList -contains '--safe-mode'              | Should -BeTrue
                $ArgumentList -contains '--tools'                  | Should -BeTrue
                $ArgumentList -contains '--disallowedTools'        | Should -BeTrue
                $ArgumentList -contains 'mcp__*'                   | Should -BeTrue
                # system messages must travel via --system-prompt-file, NOT [system] in stdin
                $ArgumentList -contains '--system-prompt-file'     | Should -BeTrue
                $ArgumentList -contains '--max-turns'              | Should -BeTrue
                $ArgumentList -contains '1'                        | Should -BeTrue
                $StdinText -match '\[system\]'                     | Should -BeFalse
                $StdinText -match '\[user\]'                       | Should -BeTrue
                # the temp file should exist and contain the system message text
                $sysFileIdx = [array]::IndexOf([object[]]$ArgumentList, '--system-prompt-file')
                $sysFilePath = $ArgumentList[$sysFileIdx + 1]
                (Test-Path $sysFilePath)                           | Should -BeTrue
                (Get-Content $sysFilePath -Raw) -match 'you are helpful' | Should -BeTrue
                @{ ExitCode = 0; StdOut = $okJson }
            }
            $result = Invoke-GenAIBuildCall -Messages $msgs -Model 'claude-sonnet' -Temperature 0.2 -MaxTokens 4000
            $result | Should -Be 'GEN'
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly
        }
    }

    It 'omits the system-prompt file when no system message exists' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $msgs = @(
                @{ role = 'user'; content = 'build something without a system msg' }
            )
            $okJson = @{ type = 'result'; is_error = $false; result = 'GEN2' } | ConvertTo-Json -Depth 3
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $okJson } }
            $result = Invoke-GenAIBuildCall -Messages $msgs -Model 'claude-sonnet'
            $result | Should -Be 'GEN2'
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                -not ($ArgumentList -contains '--system-prompt-file')
            }
        }
    }

    It 'cli build failures throw' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $msgs = @( @{ role = 'user'; content = 'build something' } )
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 1; StdOut = '' } }
            { Invoke-GenAIBuildCall -Messages $msgs -Model 'claude-sonnet' } | Should -Throw '*CLI failed*'
        }
    }
}

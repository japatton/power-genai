BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIUsage (/usage, /cost)' {
    It 'registers both the usage and cost slash commands' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.Keys | Should -Contain 'usage'
            $script:GenAISlashCommands.Keys | Should -Contain 'cost'
        }
    }
    It 'prints the session token totals' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAISessionUsage = @{ Turns = 3; prompt_tokens = 100; completion_tokens = 40; total_tokens = 140 }
            $script:genAILastUsage = $null
            Get-GenAIUsage
            Should -Invoke Write-Host -ParameterFilter { $Object -match '140' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Turns' } -Times 1
        }
    }
    It 'adds a pricing note with -Cost' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAISessionUsage = @{ Turns = 1; prompt_tokens = 1; completion_tokens = 1; total_tokens = 2 }
            Get-GenAIUsage -Cost
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'pricing' } -Times 1
        }
    }
    It 'handles a missing ledger without throwing' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAISessionUsage = $null
            { Get-GenAIUsage } | Should -Not -Throw
        }
    }
}

Describe 'Set-GenAIContext window meter' {
    It 'shows the meter when given no text' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi there' })
            $before = @($script:genAIChatHistory).Count
            Set-GenAIContext -ContextDescription ''
            @($script:genAIChatHistory).Count | Should -Be $before  # meter must NOT add a turn
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Context window' } -Times 1
        }
    }
    It 'names recall in the standing line and counts its cost' {
        # /context visibility is the stated justification for accepting recall's standing-prompt cost,
        # so the label must not omit the part that can be ~1500 of those tokens.
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAIChatHistory = @()
            $script:genAIProjectContext = $null
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            $script:GenAIRecalledBlock = ('recalledword ' * 400).Trim()
            Set-GenAIContext -ContextDescription ''
            $out = $said -join "`n"
            $out | Should -Match 'standing:.*recalled'
            # ...and the block is really inside the counted figure, not just named in the label.
            $m = [regex]::Match($out, 'standing: ~(\d+) tokens')
            $m.Success | Should -BeTrue
            [int]$m.Groups[1].Value | Should -BeGreaterThan 0
            $script:GenAIRecalledBlock = ''
        }
    }
    It 'still adds a standing context note when given text' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIChatHistory = @()
            Set-GenAIContext -ContextDescription 'I am on an IL5 host'
            @($script:genAIChatHistory).Count | Should -Be 1
            $script:genAIChatHistory[0].role | Should -Be 'system'
            $script:genAIChatHistory[0].content | Should -Match 'IL5 host'
        }
    }
}

Describe 'Invoke-GenAIHeadlessChat' {
    BeforeEach {
        InModuleScope PowerGenAI {
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Resolve-GenAIProvider { @{ Name = 'stark'; Kind = 'http' } }
        }
    }
    It 'returns the plain reply text by default' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'hello world' }
            $out = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'm' -OutputFormat 'text'
            $out | Should -Be 'hello world'
        }
    }
    It 'emits JSON with reply, model and ok=true' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn {
                $script:genAILastUsage = [pscustomobject]@{ total_tokens = 9 }
                'json reply'
            }
            $out = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'mod-x' -OutputFormat 'json'
            $obj = $out | ConvertFrom-Json
            $obj.reply | Should -Be 'json reply'
            $obj.model | Should -Be 'mod-x'
            $obj.ok | Should -BeTrue
        }
    }
    It 'wraps the reply as markdown' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'body text' }
            $out = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'm' -OutputFormat 'markdown'
            $out | Should -Match '# PowerGenAI reply'
            $out | Should -Match 'body text'
        }
    }
    It 'reports ok=false in JSON when the turn fails (null reply)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { $null }
            $out = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'm' -OutputFormat 'json'
            ($out | ConvertFrom-Json).ok | Should -BeFalse
        }
    }

    # --- The failure REASON ------------------------------------------------------------------
    # The chat turn reports a gateway failure through its display callback. Headless used to pass
    # a do-nothing callback, so "Gateway error: forbidden (403)..." was discarded and the caller
    # got a generic "the turn failed".

    It 'carries the gateway error line into json.error' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { & $OnLine 'Gateway error: forbidden (403). The key lacks this model scope.' 'Red'; $null }
            $obj = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
            $obj.ok | Should -BeFalse
            $obj.error | Should -Match '403'
        }
    }

    It 'puts the gateway error line in the text-mode error record, with nothing on stdout' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { & $OnLine 'Gateway error: rate limited (429).' 'Red'; $null }
            $err = $null
            $out = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'm' -OutputFormat 'text' -ErrorVariable err -ErrorAction SilentlyContinue
            $out | Should -BeNullOrEmpty
            [string]$err[0] | Should -Match '429'
            $global:LASTEXITCODE | Should -Be 1
        }
    }

    It 'ignores non-error display lines when collecting the reason' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { & $OnLine 'recalled: some-fact' 'notice-dim'; $null }
            $obj = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
            $obj.error | Should -Not -Match 'recalled'
            $obj.error | Should -Match 'produced no reply'
        }
    }

    It 'reports error = null on success' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'fine' }
            $obj = Invoke-GenAIHeadlessChat -Prompt 'hi' -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
            $obj.ok | Should -BeTrue
            $obj.error | Should -BeNullOrEmpty
        }
    }

    # --- Slash commands ----------------------------------------------------------------------

    It 'runs a prompt-building command and sends the prompt it BUILT, not the typed line' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { "sent: $UserInput" }
            $out = Invoke-GenAIHeadlessChat -Prompt '/oneshot-script count lines in a file' -Model 'm'
            $out | Should -Match 'count lines in a file'
            $out | Should -Match 'CmdletBinding' -Because "the skill's instruction body must be what reaches the model"
            $out | Should -Not -Match '^sent: /oneshot-script'
        }
    }

    It 'refuses an Action command, and never calls the model or the command' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'should not run' }
            $script:hlRan = $false
            $script:GenAISlashCommands['hl-action-probe'] = @{ Type = 'Action'; Description = 'x'; Action = { $script:hlRan = $true } }
            try {
                $obj = Invoke-GenAIHeadlessChat -Prompt '/hl-action-probe now' -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
                $obj.ok | Should -BeFalse
                $obj.error | Should -Match 'not a prompt-building command'
                $script:hlRan | Should -BeFalse -Because 'an Action command can write, and headless input may not be human-typed'
                Should -Invoke Invoke-GenAIChatTurn -Times 0 -Exactly
            } finally { $script:GenAISlashCommands.Remove('hl-action-probe') }
        }
    }

    It 'refuses <Cmd> as needing the interactive UI' -ForEach @(@{ Cmd = '/buildfeature a thing' }, @{ Cmd = '/task run all' }) {
        InModuleScope PowerGenAI -Parameters @{ Cmd = $Cmd } {
            param($Cmd)
            Mock Invoke-GenAIChatTurn { 'should not run' }
            $obj = Invoke-GenAIHeadlessChat -Prompt $Cmd -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
            $obj.ok | Should -BeFalse
            $obj.error | Should -Match 'interactive UI'
            Should -Invoke Invoke-GenAIChatTurn -Times 0 -Exactly
        }
    }

    It 'treats a mistyped command as an error instead of sending it to the model' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'should not run' }
            $obj = Invoke-GenAIHeadlessChat -Prompt '/sumarize-log app.log' -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
            $obj.ok | Should -BeFalse
            $obj.error | Should -Match 'Unknown command: /sumarize-log'
            Should -Invoke Invoke-GenAIChatTurn -Times 0 -Exactly
        }
    }

    It 'still sends <P> to the model as plain text' -ForEach @(
        @{ P = '/var/log/syslog shows OOM kills, why?' }
        @{ P = '#include <stdio.h> - what does this line do' }
        @{ P = '!important in CSS: explain' }
        @{ P = '?' }
    ) {
        InModuleScope PowerGenAI -Parameters @{ P = $P } {
            param($P)
            Mock Invoke-GenAIChatTurn { "sent: $UserInput" }
            Invoke-GenAIHeadlessChat -Prompt $P -Model 'm' | Should -Be "sent: $P"
        }
    }

    It 'reports a prompt command that throws, by name' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'should not run' }
            $script:GenAISlashCommands['hl-broken-probe'] = @{ Type = 'Prompt'; Description = 'x'; Action = { throw 'no context here' } }
            try {
                $obj = Invoke-GenAIHeadlessChat -Prompt '/hl-broken-probe' -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
                $obj.error | Should -Match 'Command failed: /hl-broken-probe'
                $obj.error | Should -Match 'no context here'
            } finally { $script:GenAISlashCommands.Remove('hl-broken-probe') }
        }
    }

    It 'uses a prompt command''s own notice as the reason when it declines to build a prompt' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'should not run' }
            $script:GenAISlashCommands['hl-decline-probe'] = @{ Type = 'Prompt'; Description = 'x'; Action = { Write-Host 'Usage: /hl-decline-probe <path>' } }
            try {
                $obj = Invoke-GenAIHeadlessChat -Prompt '/hl-decline-probe' -Model 'm' -OutputFormat 'json' | ConvertFrom-Json
                $obj.error | Should -Match 'Usage: /hl-decline-probe <path>'
            } finally { $script:GenAISlashCommands.Remove('hl-decline-probe') }
        }
    }

    # --- Piped input -------------------------------------------------------------------------

    It 'attaches piped input to the turn, and clears it afterwards' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { "att=[$($script:genAIPendingAttachment.Path)|$($script:genAIPendingAttachment.Content)] in=[$UserInput]" }
            $out = Invoke-GenAIHeadlessChat -Prompt 'what went wrong?' -Model 'm' -PipedInput "line one`nline two"
            $out | Should -Match 'att=\[\(piped input\)\|line one'
            $out | Should -Match 'in=\[what went wrong\?\]' -Because 'the typed prompt stays separate so the recall scorer reads only it'
            $script:genAIPendingAttachment | Should -BeNullOrEmpty
        }
    }

    It 'clears a piped attachment even when the turn fails' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { $null }
            $null = Invoke-GenAIHeadlessChat -Prompt 'x' -Model 'm' -PipedInput 'data' -OutputFormat json
            $script:genAIPendingAttachment | Should -BeNullOrEmpty -Because 'a later interactive session in this process must not inherit it'
        }
    }

    It 'refuses piped input over the 200KB cap without calling the model' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'should not run' }
            $obj = Invoke-GenAIHeadlessChat -Prompt 'x' -Model 'm' -PipedInput ('a' * (200KB + 1)) -OutputFormat json | ConvertFrom-Json
            $obj.ok | Should -BeFalse
            $obj.error | Should -Match '200KB'
            Should -Invoke Invoke-GenAIChatTurn -Times 0 -Exactly
        }
    }
}

Describe 'Start-GenAIChat headless pipeline input' {
    It 'passes piped lines to the headless turn, joined by newlines' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIHeadlessChat { "p=[$Prompt] piped=[$PipedInput]" }
            $out = 'alpha', 'beta' | Start-GenAIChat -Prompt 'summarize' -PersistHistory:$false
            $out | Should -Be "p=[summarize] piped=[alpha`nbeta]"
        }
    }

    It 'uses piped text AS the prompt when -Prompt is absent' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIHeadlessChat { "p=[$Prompt] piped=[$PipedInput]" }
            $out = 'What is STIG?' | Start-GenAIChat -PersistHistory:$false
            $out | Should -Be 'p=[What is STIG?] piped=[]'
        }
    }

    It 'sends no piped input when nothing is piped' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIHeadlessChat { "p=[$Prompt] piped=[$PipedInput]" }
            Start-GenAIChat -Prompt 'hi' -PersistHistory:$false | Should -Be 'p=[hi] piped=[]'
        }
    }
}


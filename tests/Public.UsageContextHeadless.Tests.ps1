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
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAITokenUsage' {
    It 'formats prompt/completion/total counts' {
        InModuleScope PowerGenAI {
            $u = [pscustomobject]@{ prompt_tokens = 10; completion_tokens = 5; total_tokens = 15 }
            $s = Format-GenAITokenUsage -Usage $u
            $s | Should -Match 'prompt=10'
            $s | Should -Match 'completion=5'
            $s | Should -Match 'total=15'
        }
    }
    It 'returns empty for null usage' {
        InModuleScope PowerGenAI { Format-GenAITokenUsage -Usage $null | Should -BeNullOrEmpty }
    }
}

Describe 'ConvertFrom-GenAIStreamChunk usage' {
    It 'surfaces the usage object from a usage chunk' {
        InModuleScope PowerGenAI {
            $line = 'data: {"choices":[],"usage":{"prompt_tokens":3,"completion_tokens":4,"total_tokens":7}}'
            $c = ConvertFrom-GenAIStreamChunk -Line $line
            $c.Usage | Should -Not -BeNullOrEmpty
            $c.Usage.total_tokens | Should -Be 7
        }
    }
    It 'leaves usage null for a normal delta chunk' {
        InModuleScope PowerGenAI {
            $c = ConvertFrom-GenAIStreamChunk -Line 'data: {"choices":[{"delta":{"content":"hi"}}]}'
            $c.Text | Should -Be 'hi'
            $c.Usage | Should -BeNullOrEmpty
        }
    }
}

Describe 'Get-GenAIRetryPrompt (/retry)' {
    It 'returns the last user message and trims history to before it' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'first' },
                @{ role = 'assistant'; content = 'reply1' },
                @{ role = 'user'; content = 'second' },
                @{ role = 'assistant'; content = 'reply2' }
            )
            $r = Get-GenAIRetryPrompt -CommandInput ''
            $r | Should -Be 'second'
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIChatHistory[-1].content | Should -Be 'reply1'
        }
    }
    It 'returns empty when there is nothing to retry' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            Get-GenAIRetryPrompt -CommandInput '' | Should -BeNullOrEmpty
        }
    }
}

Describe 'retry and tokens registration' {
    It 'registers /retry (Prompt) and /tokens (Action)' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands['retry'].Type | Should -Be 'Prompt'
            $script:GenAISlashCommands['tokens'].Type | Should -Be 'Action'
        }
    }
}

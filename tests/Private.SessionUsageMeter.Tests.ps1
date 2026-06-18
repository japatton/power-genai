BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Add-GenAISessionUsage' {
    It 'lazily initializes the ledger and counts a turn' {
        InModuleScope PowerGenAI {
            $script:genAISessionUsage = $null
            Add-GenAISessionUsage -Usage $null
            $script:genAISessionUsage.Turns | Should -Be 1
            $script:genAISessionUsage.total_tokens | Should -Be 0
        }
    }
    It 'accumulates token fields across turns' {
        InModuleScope PowerGenAI {
            $script:genAISessionUsage = @{ Turns = 0; prompt_tokens = 0; completion_tokens = 0; total_tokens = 0 }
            Add-GenAISessionUsage -Usage ([pscustomobject]@{ prompt_tokens = 10; completion_tokens = 5; total_tokens = 15 })
            Add-GenAISessionUsage -Usage ([pscustomobject]@{ prompt_tokens = 20; completion_tokens = 7; total_tokens = 27 })
            $script:genAISessionUsage.Turns | Should -Be 2
            $script:genAISessionUsage.prompt_tokens | Should -Be 30
            $script:genAISessionUsage.completion_tokens | Should -Be 12
            $script:genAISessionUsage.total_tokens | Should -Be 42
        }
    }
    It 'advances only the turn count when usage is null' {
        InModuleScope PowerGenAI {
            $script:genAISessionUsage = @{ Turns = 3; prompt_tokens = 100; completion_tokens = 0; total_tokens = 100 }
            Add-GenAISessionUsage -Usage $null
            $script:genAISessionUsage.Turns | Should -Be 4
            $script:genAISessionUsage.total_tokens | Should -Be 100
        }
    }
}

Describe 'Get-GenAIContextMeter' {
    It 'reports zero for an empty conversation' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @() -Budget 12000
            $m.Messages | Should -Be 0
            $m.Tokens | Should -Be 0
            $m.Percent | Should -Be 0
        }
    }
    It 'estimates tokens with the Limit-GenAIHistory approximation (~len/4 + 4)' {
        InModuleScope PowerGenAI {
            # one message, content length 40 -> ceil(40/4)+4 = 14 tokens
            $m = Get-GenAIContextMeter -Messages @(@{ role = 'user'; content = ('x' * 40) }) -Budget 1400
            $m.Messages | Should -Be 1
            $m.Tokens | Should -Be 14
            $m.Percent | Should -Be 1   # round(100*14/1400)=1
        }
    }
    It 'clamps the percent to 100 when over budget' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @(@{ content = ('y' * 8000) }) -Budget 100
            $m.Percent | Should -Be 100
        }
    }
}

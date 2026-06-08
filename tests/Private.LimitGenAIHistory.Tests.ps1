BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Limit-GenAIHistory' {
    # Each 40-char message estimates to ceil(40/4)+4 = 14 "tokens".

    It 'returns the conversation unchanged when it fits the budget' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = 'hi' },
                @{ role = 'assistant'; content = 'hello there' }
            )
            $r = Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 1000
            $r.Count | Should -Be 2
        }
    }

    It 'drops the oldest non-system turns when over budget, preserving order' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = ('a' * 40) },        # oldest
                @{ role = 'assistant'; content = ('b' * 40) },
                @{ role = 'user'; content = ('c' * 40) },
                @{ role = 'assistant'; content = ('d' * 40) }    # newest
            )
            # budget 30: keep d(14) + c(28) ; b would be 42 > 30 -> stop. Keep c,d in order.
            $r = Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 30
            $r.Count | Should -Be 2
            (($r | ForEach-Object { ([string]$_.content)[0] }) -join '') | Should -Be 'cd'
        }
    }

    It 'always keeps system messages even when over budget' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'system'; content = ('s' * 40) },
                @{ role = 'user'; content = ('a' * 40) },
                @{ role = 'assistant'; content = ('b' * 40) },
                @{ role = 'user'; content = ('c' * 40) }         # newest
            )
            # total 56 > 20 -> trim. system kept (14); budget 6; newest c kept; b doesn't fit.
            $r = Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 20
            @($r | Where-Object { $_.role -eq 'system' }).Count | Should -Be 1
            $r[0].role | Should -Be 'system'
            ([string]$r[-1].content)[0] | Should -Be 'c'
            $r.Count | Should -Be 2
        }
    }

    It 'always keeps the newest message even if it alone exceeds the budget' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = ('a' * 40) },
                @{ role = 'user'; content = ('z' * 400) }        # newest, ~104 tokens
            )
            $r = @(Limit-GenAIHistory -Messages $msgs -MaxApproxTokens 10)
            $r.Count | Should -Be 1
            ([string]$r[-1].content)[0] | Should -Be 'z'
        }
    }

    It 'handles an empty conversation' {
        InModuleScope PowerGenAI {
            (Limit-GenAIHistory -Messages @() -MaxApproxTokens 100).Count | Should -Be 0
        }
    }

    It 'produces a FLAT messages array in the gateway body (regression: no nested [[ ]])' {
        InModuleScope PowerGenAI {
            # Replicate exactly how Start-GenAIChat builds the outbound body.
            $outbound = @() + @{ role = 'user'; content = 'hi' }
            $sendMessages = @(Limit-GenAIHistory -Messages $outbound -MaxApproxTokens 12000)
            $json = @{ model = 'm'; messages = $sendMessages } | ConvertTo-Json -Depth 10
            $json | Should -Match '"messages":\s*\[\s*\{'        # array OF message objects
            $json | Should -Not -Match '"messages":\s*\[\s*\['   # NOT an array of arrays
        }
    }
}

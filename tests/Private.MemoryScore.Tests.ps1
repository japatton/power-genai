BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:fact = @{
        Name = 'pester-5-pinned'; Description = 'suite needs version five'
        Triggers = @('pester', 'bootstrap'); Body = 'bootstrap installs six and discovery breaks'
        Type = 'project'; Source = 'human'
    }
}

Describe 'Get-GenAIMemoryScore' {
    It 'scores a trigger word from the user message at 6' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pester') -AssistantTokens @() | Should -Be 6
        }
    }
    It 'scores the same trigger word from the assistant reply at 3' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @() -AssistantTokens @('pester') | Should -Be 3
        }
    }
    It 'takes the user weight when a word is in both sources, not the sum' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pester') -AssistantTokens @('pester') | Should -Be 6
        }
    }
    It 'counts a word once at its highest field, not once per field' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            # 'bootstrap' is in BOTH Triggers (3) and Body (1). It must score 3*2=6, never 4*2=8.
            Get-GenAIMemoryScore -Memory $F -UserTokens @('bootstrap') -AssistantTokens @() | Should -Be 6
        }
    }
    It 'scores a name or description word at 4 from the user' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pinned') -AssistantTokens @() | Should -Be 4
            Get-GenAIMemoryScore -Memory $F -UserTokens @('suite') -AssistantTokens @() | Should -Be 4
        }
    }
    It 'scores a body-only word at 2 from the user' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('discovery') -AssistantTokens @() | Should -Be 2
        }
    }
    It 'sums across distinct matched words' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            # pester (trigger, 6) + discovery (body, 2) = 8
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pester', 'discovery') -AssistantTokens @() | Should -Be 8
        }
    }
    It 'scores zero when nothing matches' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('kubernetes') -AssistantTokens @('helm') | Should -Be 0
            Get-GenAIMemoryScore -Memory $F -UserTokens @() -AssistantTokens @() | Should -Be 0
        }
    }
    It 'matches a mis-cased token, so the score cannot fail silently on casing' {
        # Both token sets were default (ordinal) HashSets while the field weight map was a
        # case-INsensitive @{}, so 'Pester' scored 0 where 'pester' scored 6 - the fourth instance of
        # this class on this branch. Production callers pass the tokenizer's lowercased output, so
        # nothing broke visibly; that is exactly why the guarantee has to be tested at the matcher.
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            $lower = Get-GenAIMemoryScore -Memory $F -UserTokens @('pester') -AssistantTokens @()
            $lower | Should -BeGreaterThan 0
            Get-GenAIMemoryScore -Memory $F -UserTokens @('Pester') -AssistantTokens @() | Should -Be $lower
            Get-GenAIMemoryScore -Memory $F -UserTokens @('PESTER') -AssistantTokens @() | Should -Be $lower
            # The assistant set is the second, separately-constructed HashSet - cover it too.
            $asst = Get-GenAIMemoryScore -Memory $F -UserTokens @() -AssistantTokens @('pester')
            $asst | Should -BeGreaterThan 0
            Get-GenAIMemoryScore -Memory $F -UserTokens @() -AssistantTokens @('PeStEr') | Should -Be $asst
        }
    }
    It 'tolerates a record with missing or empty fields' {
        InModuleScope PowerGenAI {
            $bare = @{ Name = 'bare'; Description = ''; Triggers = @(); Body = '' }
            { Get-GenAIMemoryScore -Memory $bare -UserTokens @('bare') -AssistantTokens @() } | Should -Not -Throw
            Get-GenAIMemoryScore -Memory $bare -UserTokens @('bare') -AssistantTokens @() | Should -Be 4
        }
    }
}

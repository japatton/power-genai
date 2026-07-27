BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:cand = @{
        Name = 'pester-pin'; Description = 'the suite needs pester five not six'
        Type = 'project'; Body = 'bootstrap installs pester six and discovery breaks badly'
        Triggers = @('pester', 'bootstrap', 'discovery')
    }
}

Describe 'Resolve-GenAIDistillTarget' {
    It 'returns new when there are no memories' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories @()
            $r.Disposition | Should -Be 'new'
            $r.Target | Should -BeNullOrEmpty
        }
    }
    It 'returns new when nothing scores above the threshold' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $unrelated = @(@{ Name = 'k8s'; Description = 'kubernetes helm charts'; Triggers = @('helm'); Body = 'unrelated entirely'; Source = 'distilled' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $unrelated).Disposition | Should -Be 'new'
        }
    }
    It 'DISCARDS when the best match is a human-authored fact' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $human = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'human' })
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories $human
            $r.Disposition | Should -Be 'discard'
        }
    }
    It 'returns update when the best match is a distilled fact' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled' })
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories $dist
            $r.Disposition | Should -Be 'update'
            $r.Target.Name | Should -Be 'pester-pin'
        }
    }
    It 'prefers the highest-scoring match when several are above the threshold' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            # Both fixtures must clear the threshold (12) for this test to exercise "pick the
            # highest scorer" rather than "pick the only one that qualifies". Observed via the real
            # Get-GenAIMemoryScore (through Resolve-GenAIDistillTarget itself): medium = 20,
            # strong = 40 - both comfortably above 12, and clearly distinct from each other.
            $medium = @{ Name = 'medium'; Description = 'pester bootstrap discovery'; Triggers = @('pester', 'bootstrap'); Body = 'breaks badly'; Source = 'distilled' }
            $strong = @{ Name = 'strong'; Description = 'the suite needs pester five not six'; Triggers = @('pester', 'bootstrap', 'discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled' }

            (Resolve-GenAIDistillTarget -Candidate $C -Memories @($medium)).Score | Should -Be 20
            (Resolve-GenAIDistillTarget -Candidate $C -Memories @($strong)).Score | Should -Be 40
            (Resolve-GenAIDistillTarget -Candidate $C -Memories @($medium)).Score | Should -BeGreaterThan 12
            (Resolve-GenAIDistillTarget -Candidate $C -Memories @($strong)).Score | Should -BeGreaterThan 12

            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories @($medium, $strong)
            $r.Target.Name | Should -Be 'strong'
            $r.Score | Should -Be 40
        }
    }
    It 'pins the threshold boundary: a score of exactly 11 would-be-new, 12 is update' {
        InModuleScope PowerGenAI {
            # This test builds its own candidate/memory pair (below) rather than reusing
            # $script:cand, so no outer variable needs to cross into module scope here.
            #
            # NOTE: Get-GenAIMemoryScore's sourceWeight is 2 (user) or 1 (assistant), but
            # Resolve-GenAIDistillTarget ALWAYS calls it with -AssistantTokens @() - so every
            # matched word contributes fieldWeight(1|2|3) * sourceWeight(0|2), i.e. one of
            # {0, 2, 4, 6}. Any sum of those terms is even, so an exact score of 11 is
            # mathematically unreachable through this function - confirmed empirically with a
            # 200-sample randomized sweep (every observed score was even: 0,2,4,...,44) before
            # writing this test. The tightest achievable boundary pair is therefore 10 (one point
            # below the nearest even number under 12) and 12 (exactly at the threshold) - this
            # still pins the constant precisely: changing Threshold to anything in (10, 12] would
            # flip the disposition of one of these two fixtures.
            $boundaryCand = @{
                Name = 'boundary-alpha'; Description = 'bravo charlie'
                Body = 'delta echo foxtrot'; Triggers = @('golf')
            }
            # Score 10 = trigger 'boundary' (3 * 2 = 6) + name/description 'alpha' (2 * 2 = 4).
            $justBelow = @{ Name = ''; Description = 'alpha'; Triggers = @('boundary'); Body = ''; Source = 'distilled' }
            # Score 12 = two trigger words 'boundary' + 'bravo' (3 * 2 = 6 each).
            $atThreshold = @{ Name = ''; Description = ''; Triggers = @('boundary', 'bravo'); Body = ''; Source = 'distilled' }

            $rBelow = Resolve-GenAIDistillTarget -Candidate $boundaryCand -Memories @($justBelow)
            $rBelow.Score | Should -Be 10
            $rBelow.Disposition | Should -Be 'new'

            $rAt = Resolve-GenAIDistillTarget -Candidate $boundaryCand -Memories @($atThreshold)
            $rAt.Score | Should -Be 12
            $rAt.Disposition | Should -Be 'update'
        }
    }
    It 'treats a missing Source as human, the safer default' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $noSource = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $noSource).Disposition | Should -Be 'discard'
        }
    }
    It 'matches Source case-insensitively' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'DISTILLED' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $dist).Disposition | Should -Be 'update'
        }
    }
    It 'reports the score it used' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $dist).Score | Should -BeGreaterThan 11
        }
    }
    It 'accepts a PSCustomObject memory record without throwing' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $obj = @([pscustomobject]@{ Name = 'pester-pin'; Description = 'pester'; Triggers = @('pester'); Body = 'x'; Source = 'distilled' })
            { Resolve-GenAIDistillTarget -Candidate $C -Memories $obj } | Should -Not -Throw
        }
    }
}

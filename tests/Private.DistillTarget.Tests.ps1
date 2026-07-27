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
            $mem = @(
                @{ Name = 'weak'; Description = 'pester'; Triggers = @('pester'); Body = 'x'; Source = 'distilled' }
                @{ Name = 'strong'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled' }
            )
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $mem).Target.Name | Should -Be 'strong'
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

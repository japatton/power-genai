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
            # Reason pins WHICH check ruled: this fixture also trips the check-3 name scan, so without
            # asserting the reason the test would keep passing if the score branch stopped discarding.
            $r.Reason | Should -Be 'score'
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
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories $noSource
            $r.Disposition | Should -Be 'discard'
            $r.Reason | Should -Be 'score'   # the SCORE branch's missing-Source default, not check 3's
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

    # -- Fix round 2: the resolver now returns the WRITE COORDINATES (Name/Type/Scope), so the guard
    #    and the write can no longer disagree about which file is at stake. --

    It 'returns the candidate write coordinates for a new fact' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories @()
            $r.Disposition | Should -Be 'new'
            $r.Name  | Should -Be 'pester-pin'
            $r.Type  | Should -Be 'project'
            $r.Scope | Should -Be 'workspace'
        }
    }
    It 'returns the TARGET write coordinates for an update, not the candidate name' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @(@{ Name = 'pester-five-required'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' })
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories $dist
            $r.Disposition | Should -Be 'update'
            $r.Name  | Should -Be 'pester-five-required'
            $r.Scope | Should -Be 'workspace'
        }
    }
    It 'returns the TARGET scope for an update even when the candidate type resolves elsewhere' {
        InModuleScope PowerGenAI {
            $userCand = @{
                Name = 'pester-pin'; Description = 'the suite needs pester five not six'
                Type = 'user'; Body = 'bootstrap installs pester six and discovery breaks badly'
                Triggers = @('pester', 'bootstrap', 'discovery')
            }
            $dist = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' })
            $r = Resolve-GenAIDistillTarget -Candidate $userCand -Memories $dist
            # The candidate's own type would resolve to global; the target lives in workspace.
            (Resolve-GenAIMemoryScope -Type 'user') | Should -Be 'global'
            $r.Disposition | Should -Be 'update'
            $r.Scope | Should -Be 'workspace'
            $r.Type  | Should -Be 'project'
        }
    }
    # -- Fix round 4: the name-collision guard used to compare sanitized names IN MEMORY, which is a
    #    different namespace from the one the write resolves in (Resolve-GenAISafeNamePath's legacy
    #    ascii fallback is filesystem-dependent, so no pure comparison can see it). The occupant of
    #    the write path is now read by the caller and handed in as -CollisionTarget DATA, so the guard
    #    rules on the very file the write lands on while staying pure. --

    It 'DISCARDS when the write path is occupied by a human fact' {
        InModuleScope PowerGenAI {
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $occupant = @{ Name = 'coffee-preference'; Description = 'drinks tea'; Triggers = @('coffee'); Body = 'I only drink tea, never anything else'; Source = 'human'; Type = 'project'; Scope = 'workspace' }
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($occupant) -CollisionTarget $occupant
            $r.Score | Should -BeLessThan 12      # the scorer alone would have said 'new'
            $r.Disposition | Should -Be 'discard'
            $r.Reason | Should -Be 'collision'
        }
    }
    It 'PROMOTES a sub-threshold write-path collision with a distilled fact to update' {
        InModuleScope PowerGenAI {
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $occupant = @{ Name = 'coffee-preference'; Description = 'drinks tea'; Triggers = @('coffee'); Body = 'I only drink tea, never anything else'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' }
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($occupant) -CollisionTarget $occupant
            $r.Score | Should -BeLessThan 12
            $r.Disposition | Should -Be 'update'
            $r.Target.Body | Should -Be 'I only drink tea, never anything else'
        }
    }
    It 'keeps the QUERIED coordinates on a write-path collision, whatever the occupant stores as its name' {
        InModuleScope PowerGenAI {
            # A hand-edited file's frontmatter 'name:' need not be its own file slug ('Coffee
            # Preference' living in coffee-preference.md). Taking the occupant's stored name as the
            # write coordinates would resolve to Coffee-Preference.md - a DIFFERENT file on a
            # case-sensitive filesystem, i.e. exactly the guard-vs-write drift being closed. The
            # coordinates must stay the ones whose file was inspected.
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $occupant = @{ Name = 'Coffee Preference'; Description = 'drinks tea'; Triggers = @('coffee'); Body = 'I only drink tea, never anything else'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' }
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @() -CollisionTarget $occupant
            $r.Disposition | Should -Be 'update'
            $r.Name  | Should -Be 'coffee-preference'
            $r.Scope | Should -Be 'workspace'
        }
    }
    It 'treats an occupant with no Source as human and discards' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $occupant = @{ Name = 'pester-pin'; Description = 'unrelated'; Triggers = @(); Body = 'x'; Type = 'project'; Scope = 'workspace' }
            (Resolve-GenAIDistillTarget -Candidate $C -Memories @() -CollisionTarget $occupant).Disposition | Should -Be 'discard'
        }
    }
    It 'a human SCORE match is never un-discarded by a distilled occupant' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            # Governance is one-way: the occupant gate may tighten a disposition, never loosen one.
            $human = @{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'human'; Type = 'project'; Scope = 'workspace' }
            $occupant = @{ Name = 'pester-pin'; Description = 'unrelated'; Triggers = @(); Body = 'y'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' }
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories @($human) -CollisionTarget $occupant
            $r.Disposition | Should -Be 'discard'
            $r.Reason | Should -Be 'score'
        }
    }
    It 'a human occupant OVERRIDES a distilled score match, so the update never lands on a human file' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' }
            $humanOccupant = @{ Name = 'pester-pin'; Description = 'hand written'; Triggers = @(); Body = 'mine'; Source = 'human'; Type = 'project'; Scope = 'workspace' }
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories @($dist) -CollisionTarget $humanOccupant
            $r.Disposition | Should -Be 'discard'
        }
    }
    It 'points Target at the occupant on an update, so replaces: shows the body actually being replaced' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'SCORED-MATCH-BODY'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' }
            $occupant = @{ Name = 'pester-pin'; Description = 'd'; Triggers = @(); Body = 'OCCUPANT-BODY'; Source = 'distilled'; Type = 'project'; Scope = 'workspace'; Created = '2020-01-01T00:00:00' }
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories @($dist) -CollisionTarget $occupant
            $r.Disposition | Should -Be 'update'
            $r.Target.Body | Should -Be 'OCCUPANT-BODY'
        }
    }
    # -- M1: check 2 inspects ONE FILE, so it structurally cannot see a human fact whose stored 'name:'
    #    sanitizes to the write name while living in a differently named file. Removing the in-memory
    #    scan narrowed dedupe for the LESS-TRUSTED writer below what /remember keeps for the human one.
    #    Restored as a DISCARD-ONLY veto (this is the successor to the old NB2 test). --

    It 'M1: DISCARDS when a human record already claims the write name from another file' {
        InModuleScope PowerGenAI {
            # 'name: coffee-preference' inside notes-a.md - the store is documented as hand-editable.
            # The write path (coffee-preference.md) is VACANT, so no occupant exists to hand in and the
            # score is sub-threshold: only the in-memory scan can catch this.
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $human = @(@{ Name = 'coffee-preference'; Description = 'drinks tea'; Triggers = @('tea'); Body = 'I only drink tea, never anything else'; Source = 'human'; Type = 'project'; Scope = 'workspace'; Path = 'notes-a.md' })
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories $human -CollisionTarget $null
            $r.Score | Should -BeLessThan 12      # the scorer alone would have said 'new'
            $r.Disposition | Should -Be 'discard'
            $r.Reason | Should -Be 'stored-name'
        }
    }
    It 'M1: catches it when the stored name is not its own slug either' {
        InModuleScope PowerGenAI {
            # The exact shape of the removed NB2 test: 'Coffee Preference' sanitizes to
            # 'Coffee-Preference', which collides with the candidate slug case-insensitively.
            (ConvertTo-GenAISessionSafeName -Name 'Coffee Preference') | Should -Be 'Coffee-Preference'
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $human = @(@{ Name = 'Coffee Preference'; Description = 'drinks tea'; Triggers = @('tea'); Body = 'I only drink tea, never anything else'; Source = 'human'; Type = 'project'; Scope = 'workspace' })
            (Resolve-GenAIDistillTarget -Candidate $c -Memories $human -CollisionTarget $null).Disposition | Should -Be 'discard'
        }
    }
    It 'M1: treats a claiming record with no Source as human' {
        InModuleScope PowerGenAI {
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $noSource = @(@{ Name = 'coffee-preference'; Description = 'drinks tea'; Triggers = @('tea'); Body = 'I only drink tea, never anything else'; Type = 'project'; Scope = 'workspace' })
            (Resolve-GenAIDistillTarget -Candidate $c -Memories $noSource -CollisionTarget $null).Disposition | Should -Be 'discard'
        }
    }
    It 'M1: the scan is DISCARD-ONLY - a distilled record claiming the name still promotes to update' {
        InModuleScope PowerGenAI {
            # The scan skips 'distilled' records at all, so it can never veto a legitimate update.
            # It is the skip's PRESENCE that carries this, not its position: removing the skip
            # discards this fixture instead of offering it, while reordering the filters changes
            # nothing (they are independent 'continue' guards).
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $occupant = @{ Name = 'coffee-preference'; Description = 'drinks tea'; Triggers = @('tea'); Body = 'OCCUPANT-BODY'; Source = 'distilled'; Type = 'project'; Scope = 'workspace' }
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($occupant) -CollisionTarget $occupant
            $r.Disposition | Should -Be 'update'
            $r.Target.Body | Should -Be 'OCCUPANT-BODY'
        }
    }
    It 'M1: the scan never rewrites the coordinates or invents a write' {
        InModuleScope PowerGenAI {
            # Every outcome of the scan is a veto: a claiming record in the OTHER scope leaves the
            # disposition and the coordinates exactly as the earlier checks left them.
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $otherScope = @(@{ Name = 'coffee-preference'; Description = 'drinks tea'; Triggers = @('tea'); Body = 'b'; Source = 'human'; Type = 'user'; Scope = 'global' })
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories $otherScope -CollisionTarget $null
            $r.Disposition | Should -Be 'new'
            $r.Name  | Should -Be 'coffee-preference'
            $r.Type  | Should -Be 'project'
            $r.Scope | Should -Be 'workspace'
        }
    }
    It 'is unchanged when no occupant is handed in: a vacant write path stays new' {
        InModuleScope PowerGenAI {
            # The pure resolver has no filesystem access by design, so an in-memory record that
            # merely shares a sanitized name is NOT a collision - only the occupant of the resolved
            # write path is, and that is the caller's (Get-GenAIMemoryOccupant's) answer to give.
            $c = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            $other = @(@{ Name = 'coffee-preference'; Description = 'drinks tea'; Triggers = @('coffee'); Body = 'I only drink tea, never anything else'; Source = 'human'; Type = 'user'; Scope = 'global' })
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories $other -CollisionTarget $null
            $r.Disposition | Should -Be 'new'
            $r.Reason | Should -Be 'none'
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:now = [datetime]'2026-07-27T12:00:00'
}

Describe 'Format-GenAIMemoryStaleness' {
    It 'flags a fact never recalled and older than the threshold' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'old'; Updated = '2026-01-01T00:00:00' }
            $r = Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N
            $r.IsStale | Should -BeTrue
            $r.RecallText | Should -Match 'never'
        }
    }
    It 'does NOT flag an old fact that has been recalled' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'old-but-used'; Scope = 'global'; Updated = '2026-01-01T00:00:00' }
            $stats = @{ (Get-GenAIMemoryStatKey -Memory $m) = @{ LastRecalled = '2026-07-20T00:00:00'; RecallCount = 3 } }
            (Format-GenAIMemoryStaleness -Memory $m -Stats $stats -Now $N).IsStale | Should -BeFalse
        }
    }
    It 'does NOT flag a recent fact that has never been recalled' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'fresh'; Updated = '2026-07-25T00:00:00' }
            (Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N).IsStale | Should -BeFalse
        }
    }
    It 'reports age in days' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'x'; Updated = '2026-07-17T12:00:00' }
            (Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N).AgeText | Should -Match '10d'
        }
    }
    It 'does not throw and is not stale when Updated is unparseable' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'bad'; Updated = 'not-a-date' }
            $r = Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N
            $r.IsStale | Should -BeFalse
            $r.AgeText | Should -Be '?'
        }
    }
    It 'honours a custom threshold' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'x'; Updated = '2026-07-17T12:00:00' }
            (Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N -StaleDays 5).IsStale | Should -BeTrue
        }
    }

    # --- Final review, MINOR 5: statistics are read per scope, not per name ----------------------
    It 'does not let one scope''s recalls suppress the other scope''s stale flag' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            # Same name, two scopes, two different facts. Keyed on name alone, the global copy's
            # recalls silently vouched for a workspace copy nobody had ever used.
            $globalFact = @{ Name = 'shared'; Scope = 'global'; Path = '/m/global/shared.md'
                             Updated = '2026-01-01T00:00:00' }
            $wsFact = @{ Name = 'shared'; Scope = 'workspace'; Path = '/m/workspaces/wd/shared.md'
                         Updated = '2026-01-01T00:00:00' }
            $stats = @{ (Get-GenAIMemoryStatKey -Memory $globalFact) = @{ LastRecalled = '2026-07-20T00:00:00'; RecallCount = 4 } }
            (Format-GenAIMemoryStaleness -Memory $globalFact -Stats $stats -Now $N).IsStale | Should -BeFalse
            (Format-GenAIMemoryStaleness -Memory $wsFact -Stats $stats -Now $N).IsStale | Should -BeTrue
            (Format-GenAIMemoryStaleness -Memory $wsFact -Stats $stats -Now $N).RecallText | Should -Be 'never'
        }
    }
    It 'does not let ONE WORKSPACE''s recalls vouch for the same name in ANOTHER workspace' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            # The half a literal 'workspace:<name>' key would still have merged: Scope is only ever
            # the two-value enum, so it says nothing about WHICH workspace. The key carries the
            # fact's own store directory for exactly this case.
            $inA = @{ Name = 'pester-pin'; Scope = 'workspace'; Path = '/m/workspaces/proj-a/pester-pin.md'
                      Updated = '2026-01-01T00:00:00' }
            $inB = @{ Name = 'pester-pin'; Scope = 'workspace'; Path = '/m/workspaces/proj-b/pester-pin.md'
                      Updated = '2026-01-01T00:00:00' }
            (Get-GenAIMemoryStatKey -Memory $inA) | Should -Not -Be (Get-GenAIMemoryStatKey -Memory $inB)
            $stats = @{ (Get-GenAIMemoryStatKey -Memory $inA) = @{ LastRecalled = '2026-07-20T00:00:00'; RecallCount = 9 } }
            (Format-GenAIMemoryStaleness -Memory $inA -Stats $stats -Now $N).IsStale | Should -BeFalse
            (Format-GenAIMemoryStaleness -Memory $inB -Stats $stats -Now $N).IsStale | Should -BeTrue
        }
    }
    It 'falls back to a pre-(scope,name) name-only statistics entry' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            # A sidecar written before the key change is name-only. Until the entry migrates (on the
            # fact's next recall), the old counter must still count - otherwise upgrading would flag
            # a pile of facts 'stale' that the user demonstrably uses.
            $m = @{ Name = 'legacy'; Scope = 'workspace'; Path = '/m/workspaces/wd/legacy.md'
                    Updated = '2026-01-01T00:00:00' }
            $stats = @{ 'legacy' = @{ LastRecalled = '2026-07-20T00:00:00'; RecallCount = 2 } }
            $r = Format-GenAIMemoryStaleness -Memory $m -Stats $stats -Now $N
            $r.IsStale | Should -BeFalse
            $r.RecallText | Should -Be 'x2'
        }
    }

    # --- Final review, MINOR 8: the design promises "when it was last recalled" ------------------
    It 'reports how long ago the fact was last recalled' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'used'; Scope = 'global'; Path = '/m/global/used.md'; Updated = '2026-01-01T00:00:00' }
            $stats = @{ (Get-GenAIMemoryStatKey -Memory $m) = @{ LastRecalled = '2026-07-20T12:00:00'; RecallCount = 3 } }
            (Format-GenAIMemoryStaleness -Memory $m -Stats $stats -Now $N).LastRecalledText | Should -Be '7d'
        }
    }
    It 'leaves last-recalled empty for a never-recalled fact and for an unparseable timestamp' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'x'; Scope = 'global'; Path = '/m/global/x.md'; Updated = '2026-07-25T00:00:00' }
            (Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N).LastRecalledText | Should -Be ''
            $bad = @{ (Get-GenAIMemoryStatKey -Memory $m) = @{ LastRecalled = 'not-a-date'; RecallCount = 1 } }
            $r = Format-GenAIMemoryStaleness -Memory $m -Stats $bad -Now $N
            $r.LastRecalledText | Should -Be ''
            $r.RecallText | Should -Be 'x1'
        }
    }
}

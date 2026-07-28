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
            $m = @{ Name = 'old-but-used'; Updated = '2026-01-01T00:00:00' }
            $stats = @{ 'old-but-used' = @{ LastRecalled = '2026-07-20T00:00:00'; RecallCount = 3 } }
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
}

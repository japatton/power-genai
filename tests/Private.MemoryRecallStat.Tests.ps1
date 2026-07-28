BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'recall statistics' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI {
            $script:GenAIRecallStats = $null
            $script:GenAIRecallStatsRoot = $null
        }
    }

    It 'counts a recall in memory and persists it on flush' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            Save-GenAIMemoryRecallStat -Root $R
            $script:GenAIRecallStats = $null
            $reloaded = Get-GenAIMemoryRecallStat -Root $R
            $reloaded['pester-pin'].RecallCount | Should -Be 2
            $reloaded['pester-pin'].LastRecalled | Should -Not -BeNullOrEmpty
        }
    }
    It 'writes NO file until flushed - at the explicit root AND at the default (unqualified) root' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # The natural form of "give Update-GenAIMemoryRecallStat immediate IO" flushes to the
            # DEFAULT app-data root, since that function takes no -Root at all. Redirecting the
            # default root to a second TestDrive path (rather than only checking the explicit $R)
            # is what makes this test able to catch that regression - unmocked, it would previously
            # pass vacuously while silently writing under the user's real ~/.config/PowerGenAI.
            $defaultRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '-default')
            Mock Get-GenAIAppDataRoot { $defaultRoot }

            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('pester-pin')

            $sideAtRoot = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.recall-stats.json'
            $sideAtDefault = Join-Path (Get-GenAIMemoryPath -Scope root) '.recall-stats.json'
            Test-Path -LiteralPath $sideAtRoot | Should -BeFalse
            Test-Path -LiteralPath $sideAtDefault | Should -BeFalse

            Save-GenAIMemoryRecallStat -Root $R
            Test-Path -LiteralPath $sideAtRoot | Should -BeTrue
            Test-Path -LiteralPath $sideAtDefault | Should -BeFalse
        }
    }
    It 'returns an empty table and does not throw on a corrupt (unparsable) sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            'not json {{{' | Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
            { Get-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
            (Get-GenAIMemoryRecallStat -Root $R).Keys.Count | Should -Be 0
        }
    }
    It 'returns an empty table for a bare JSON array sidecar and does not compound the corruption on flush' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $sidecar = Join-Path $dir '.recall-stats.json'
            '[]' | Set-Content -LiteralPath $sidecar -Encoding UTF8
            { Get-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
            $stats = Get-GenAIMemoryRecallStat -Root $R
            $stats.Keys.Count | Should -Be 0

            # Without a shape check, foreach ($obj.PSObject.Properties) over a parsed empty array
            # harvests the array's own CLR reflection properties (Length, Count, Rank, SyncRoot,
            # IsFixedSize) as if they were fact names. Recording a recall and flushing must not
            # re-emit any of those onto disk, self-healing the sidecar instead of compounding it.
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            Save-GenAIMemoryRecallStat -Root $R
            $onDisk = Get-Content -LiteralPath $sidecar -Raw
            $onDisk | Should -Not -Match 'Length'
            $onDisk | Should -Not -Match 'SyncRoot'
            $onDisk | Should -Not -Match 'IsFixedSize'
            $onDisk | Should -Match 'pester-pin'
        }
    }
    It 'returns an empty table for a quoted-string sidecar (parses fine, wrong shape)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            '"just a string"' | Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
            { Get-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
            (Get-GenAIMemoryRecallStat -Root $R).Keys.Count | Should -Be 0
        }
    }
    It 'skips an entry whose value is a scalar rather than a stat record' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            '{"pester-pin": 5}' | Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
            (Get-GenAIMemoryRecallStat -Root $R).Keys.Count | Should -Be 0
        }
    }
    It 'keeps a well-formed entry and drops a malformed sibling in the same sidecar (does not compound corruption)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $json = '{"good-fact": {"LastRecalled": "2026-01-01T00:00:00", "RecallCount": 3}, "bad-fact": "oops"}'
            $json | Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
            $stats = Get-GenAIMemoryRecallStat -Root $R
            $stats.Keys | Should -Contain 'good-fact'
            $stats.Keys | Should -Not -Contain 'bad-fact'
            $stats['good-fact'].RecallCount | Should -Be 3

            # And the compounding-corruption path is closed: flushing this loaded state must not
            # re-emit CLR reflection keys (Length/Count/SyncRoot/...) for the dropped entry.
            Save-GenAIMemoryRecallStat -Root $R
            $onDisk = Get-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Raw
            $onDisk | Should -Not -Match 'SyncRoot'
            $onDisk | Should -Not -Match 'IsFixedSize'
        }
    }
    It 'returns an empty table and writes no error output when the sidecar path is a directory' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path (Join-Path $dir '.recall-stats.json') -Force | Out-Null
            $merged = @(Get-GenAIMemoryRecallStat -Root $R 2>&1)
            $errs = @($merged | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
            $errs.Count | Should -Be 0
            $result = @($merged | Where-Object { $_ -is [hashtable] })[0]
            $result.Keys.Count | Should -Be 0
        }
    }
    It 'is keyed by Root - a call with a different root reads that root''s own file, not a stale cache' {
        InModuleScope PowerGenAI -Parameters @{ RootA = $script:root } {
            param($RootA)
            $rootB = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))

            Get-GenAIMemoryRecallStat -Root $RootA | Out-Null
            Update-GenAIMemoryRecallStat -Name @('fact-a')
            Save-GenAIMemoryRecallStat -Root $RootA

            $dirB = Get-GenAIMemoryPath -Scope root -Root $rootB
            New-Item -ItemType Directory -Path $dirB -Force | Out-Null
            (@{ 'fact-b' = @{ LastRecalled = 'x'; RecallCount = 5 } } | ConvertTo-Json) |
                Set-Content -LiteralPath (Join-Path $dirB '.recall-stats.json') -Encoding UTF8

            # Cache is currently populated from RootA (the flush above doesn't clear the load cache) -
            # a call for RootB must read RootB's own file, not silently return RootA's cached table.
            $fromA = Get-GenAIMemoryRecallStat -Root $RootA
            $fromA.Keys | Should -Contain 'fact-a'

            $fromB = Get-GenAIMemoryRecallStat -Root $rootB
            $fromB.Keys | Should -Contain 'fact-b'
            $fromB.Keys | Should -Not -Contain 'fact-a'
        }
    }
    It 'never throws when the flush fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('x')
            Mock Set-Content { throw 'read-only volume' }
            { Save-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
        }
    }
}

Describe 'THE INVARIANT: recall never writes to a memory file and never commits' {
    It 'a recall changes no memory file and produces no commit' {
        InModuleScope PowerGenAI {
            $R = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'pester-pin'; Description = 'the suite needs pester five'; Type = 'project'
                    Triggers = @('pester', 'suite'); Source = 'human'
                    Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: pester-pin (workspace, human)'
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R

            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            $before = @(Get-GenAIGitLog -RepoPath $repo).Count
            $hashBefore = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
            $mtimeBefore = (Get-Item -LiteralPath $p).LastWriteTimeUtc

            Update-GenAIRecallBlock -UserText 'what about pester and the suite?' -AssistantText ''

            (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash | Should -Be $hashBefore
            (Get-Item -LiteralPath $p).LastWriteTimeUtc | Should -Be $mtimeBefore
            @(Get-GenAIGitLog -RepoPath $repo).Count | Should -Be $before
        }
    }
}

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
            Update-GenAIMemoryRecallStat -Root $R -Key @('workspace:pester-pin')
            Update-GenAIMemoryRecallStat -Root $R -Key @('workspace:pester-pin')
            Save-GenAIMemoryRecallStat -Root $R
            $script:GenAIRecallStats = $null
            $reloaded = Get-GenAIMemoryRecallStat -Root $R
            $reloaded['workspace:pester-pin'].RecallCount | Should -Be 2
            $reloaded['workspace:pester-pin'].LastRecalled | Should -Not -BeNullOrEmpty
        }
    }

    # --- Final review, CRITICAL 1: the load -> accumulate -> flush ROUND TRIP ---------------------
    #
    # The gap that let the defect ship. Every previous test either loaded explicitly first (which
    # production only does when the user happens to run /memory list) or asserted on a single
    # session's table, so nothing exercised what a plain session actually does: recall on every turn,
    # never touch /memory list, flush the whole table over the sidecar on exit. Update seeded an
    # EMPTY table in that case, so the flush destroyed every fact it had not personally seen.
    #
    # Mutation check for anyone editing this: delete the Get-GenAIMemoryRecallStat call from
    # Update-GenAIMemoryRecallStat and this test must fail (beta vanishes, alpha regresses to 1).
    It 'accumulates across sessions - a session that never runs /memory list must not wipe the sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $fresh = { $script:GenAIRecallStats = $null; $script:GenAIRecallStatsRoot = $null }

            # --- session 1: recalls alpha and beta twice each, then exits (flush at session close).
            # NOTE: no Get-GenAIMemoryRecallStat call anywhere - that is the whole point. A session
            # only loads via /memory list, which an ordinary session never runs.
            & $fresh
            Update-GenAIMemoryRecallStat -Root $R -Key @('global:alpha', 'workspace:beta')
            Update-GenAIMemoryRecallStat -Root $R -Key @('global:alpha', 'workspace:beta')
            Save-GenAIMemoryRecallStat -Root $R

            # --- session 2 (fresh process): recalls ONLY alpha, then exits.
            & $fresh
            Update-GenAIMemoryRecallStat -Root $R -Key @('global:alpha')
            Save-GenAIMemoryRecallStat -Root $R

            # --- session 3 reads what actually survived on disk.
            & $fresh
            $final = Get-GenAIMemoryRecallStat -Root $R
            $final['workspace:beta'] | Should -Not -BeNullOrEmpty -Because 'session 2 must not destroy a fact it never recalled'
            $final['workspace:beta'].RecallCount | Should -Be 2
            $final['global:alpha'].RecallCount | Should -Be 3 -Because 'counts accumulate across sessions, never restart'
        }
    }
    It 'loading is a READ - the accumulate path creates no sidecar when none exists' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # The Critical 1 fix put a loader on the per-turn recall path. It must stay a read: the
            # sub-project's central invariant is that recall never writes.
            Update-GenAIMemoryRecallStat -Root $R -Key @('global:alpha')
            Test-Path -LiteralPath (Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.recall-stats.json') |
                Should -BeFalse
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
            Update-GenAIMemoryRecallStat -Root $R -Key @('workspace:pester-pin')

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
            Update-GenAIMemoryRecallStat -Root $R -Key @('workspace:pester-pin')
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
            Update-GenAIMemoryRecallStat -Root $RootA -Key @('fact-a')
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
            Update-GenAIMemoryRecallStat -Root $R -Key @('global:x')
            Mock Set-Content { throw 'read-only volume' }
            { Save-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
        }
    }

    # --- Final review, MINOR 4: LastRecalled must round-trip ------------------------------------
    It 'round-trips LastRecalled in the sortable format, not the current culture''s' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # ConvertFrom-Json turns the stored ISO string into a real [datetime]; stringifying THAT
            # re-emits "01/01/2026 00:00:00" (or whatever the box's culture says), which the next
            # flush would persist - the field drifts into a locale-dependent spelling nothing can
            # reliably parse. Load-then-flush must leave the shape unchanged.
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $sidecar = Join-Path $dir '.recall-stats.json'
            '{"global:dated": {"LastRecalled": "2026-01-02T03:04:05", "RecallCount": 1}}' |
                Set-Content -LiteralPath $sidecar -Encoding UTF8

            $stats = Get-GenAIMemoryRecallStat -Root $R
            $stats['global:dated'].LastRecalled | Should -Be '2026-01-02T03:04:05'

            Save-GenAIMemoryRecallStat -Root $R
            (Get-Content -LiteralPath $sidecar -Raw) | Should -Match '2026-01-02T03:04:05'
            (Get-Content -LiteralPath $sidecar -Raw) | Should -Not -Match '01/02/2026'
        }
    }

    # --- Final review, MINOR 5: keys are (scope, name), and a legacy sidecar migrates ------------
    It 'keeps separate counters for the same name in two scopes and in two workspaces' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # The design keys on scope, not name. Sharing one counter let a recall of one copy
            # suppress another copy's legitimate 'stale' flag. Keys come from the real key builder,
            # so this test cannot drift from what the recall path actually records.
            $inGlobal = @{ Name = 'pester-pin'; Scope = 'global'; Path = '/m/global/pester-pin.md' }
            $inA = @{ Name = 'pester-pin'; Scope = 'workspace'; Path = '/m/workspaces/proj-a/pester-pin.md' }
            $inB = @{ Name = 'pester-pin'; Scope = 'workspace'; Path = '/m/workspaces/proj-b/pester-pin.md' }
            $kG = Get-GenAIMemoryStatKey -Memory $inGlobal
            $kA = Get-GenAIMemoryStatKey -Memory $inA
            $kB = Get-GenAIMemoryStatKey -Memory $inB
            @($kG, $kA, $kB) | Select-Object -Unique | Should -HaveCount 3

            Update-GenAIMemoryRecallStat -Root $R -Key @($kA)
            Update-GenAIMemoryRecallStat -Root $R -Key @($kA)
            $stats = Get-GenAIMemoryRecallStat -Root $R
            $stats[$kA].RecallCount | Should -Be 2
            $stats.ContainsKey($kG) | Should -BeFalse
            $stats.ContainsKey($kB) | Should -BeFalse
        }
    }
    It 'migrates a pre-(scope,name) sidecar entry onto the scoped key, without losing or double-counting it' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            '{"pester-pin": {"LastRecalled": "2026-01-02T03:04:05", "RecallCount": 7}}' |
                Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8

            # Loading keeps the legacy entry verbatim - nothing is discarded on read.
            $stats = Get-GenAIMemoryRecallStat -Root $R
            $stats['pester-pin'].RecallCount | Should -Be 7

            # The first scoped recall adopts that history and retires the legacy key.
            $key = Get-GenAIMemoryStatKey -Memory @{ Name = 'pester-pin'; Scope = 'workspace'
                                                     Path = '/m/workspaces/wd/pester-pin.md' }
            Update-GenAIMemoryRecallStat -Root $R -Key @($key)
            $stats[$key].RecallCount | Should -Be 8
            $stats.ContainsKey('pester-pin') | Should -BeFalse -Because 'keeping both would double-count the same fact'
        }
    }
}

Describe 'THE INVARIANT: recall never writes to a memory file and never commits' {
    It 'a recall changes no memory file and produces no commit' {
        InModuleScope PowerGenAI {
            $R = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:GenAIRecallStats = $null
            $script:GenAIRecallStatsRoot = $null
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

            # MANY consecutive recalls, not one: the Critical 1 fix put a sidecar LOAD on this path,
            # and a load that ever became a load-or-create (or that a future edit turned into a
            # flush) would break the invariant on the second turn, not the first.
            1..10 | ForEach-Object {
                Update-GenAIRecallBlock -UserText 'what about pester and the suite?' -AssistantText '' -Root $R
            }
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin' -Because 'the recall must actually have happened for this to prove anything'

            (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash | Should -Be $hashBefore
            (Get-Item -LiteralPath $p).LastWriteTimeUtc | Should -Be $mtimeBefore
            @(Get-GenAIGitLog -RepoPath $repo).Count | Should -Be $before
            # And the sidecar itself - the one file recall is allowed to know about - stays unwritten
            # until an explicit flush.
            Test-Path -LiteralPath (Join-Path $repo '.recall-stats.json') | Should -BeFalse
        }
    }
    It 'counts every one of those recalls, scoped to the fact''s own scope' {
        InModuleScope PowerGenAI {
            $R = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:GenAIRecallStats = $null
            $script:GenAIRecallStatsRoot = $null
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'pester-pin'; Description = 'the suite needs pester five'; Type = 'project'
                    Triggers = @('pester', 'suite'); Source = 'human'
                    Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: pester-pin (workspace, human)' | Out-Null
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R

            1..3 | ForEach-Object {
                Update-GenAIRecallBlock -UserText 'what about pester and the suite?' -AssistantText '' -Root $R
            }
            # The key is asserted through the same builder the formatter looks up with, and against
            # the REAL record the recall path used - so producer and consumer are pinned together.
            $rec = @($script:GenAIMemory | Where-Object { $_.Name -eq 'pester-pin' })[0]
            $expected = Get-GenAIMemoryStatKey -Memory $rec
            $expected | Should -Match '^workspace:.+:pester-pin$'
            $stats = Get-GenAIMemoryRecallStat -Root $R
            $stats[$expected].RecallCount | Should -Be 3
            $stats.ContainsKey('pester-pin') | Should -BeFalse -Because 'the wiring must emit the scope-qualified key, not the bare name'
        }
    }
}

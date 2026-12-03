BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoGit = $env:POWERGENAI_NO_MEMORY_GIT
}
AfterAll {
    if ($null -eq $script:origNoGit) { Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_MEMORY_GIT = $script:origNoGit }
}

Describe 'Restore-GenAIMemoryPrevious' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'first'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'ORIGINAL' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: first (workspace, human)' | Out-Null
        }
    }

    # NOTE: the captured return value is deliberately named $res, never $r/$R/any case-variant of
    # the -Root parameter. PowerShell variable names are case-INSENSITIVE, so a same-scope
    # "$r = Restore-GenAIMemoryPrevious -Root $R" silently clobbers $R itself with the returned
    # hashtable - any later "-Root $R" in the same block then passes a hashtable as -Root instead
    # of the test's path, and downstream calls quietly return nothing instead of throwing. This bit
    # the very first draft of this file (a "Should -Not -Contain 'second'" kept passing vacuously
    # because the list was silently empty, not because 'second' was actually absent).

    It 'UNDOES A CREATION by deleting the file the restore leaves behind' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Test-Path -LiteralPath $p | Should -BeTrue
            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeTrue
            Test-Path -LiteralPath $p | Should -BeFalse
            $names = @(Get-GenAIMemoryList -Root $R -WorkingDir 'wd' | ForEach-Object { $_.Name })
            $names | Should -Not -Contain 'second'
            $names | Should -Contain 'first'
        }
    }
    It 'undoes an edit by restoring the previous body' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'first'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u2'; Body = 'CHANGED' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'update: first' | Out-Null
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            $back = @(Get-GenAIMemoryList -Root $R -WorkingDir 'wd' | Where-Object { $_.Name -eq 'first' })[0]
            $back.Body.Trim() | Should -Be 'ORIGINAL'
        }
    }
    It 'undoes a deletion by bringing the file back' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Remove-Item -LiteralPath $p -Force
            Save-GenAIMemoryHistoryPoint -Message 'rm: first (workspace, human)' -Root $R | Out-Null
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'refreshes the store cache so the prompt matches disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'ghost'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: ghost (workspace, human)' | Out-Null
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'ghost'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            $script:GenAIMemoryIndex | Should -Not -Match 'ghost'
        }
    }
    It 'is itself committed, so undo can be undone' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            (Get-GenAIMemoryHistory -Root $R)[0].Subject | Should -Match '^undo: revert'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'reports nothing to undo when there is a single commit' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeFalse
            $res.Reason | Should -Match 'nothing to undo'
        }
    }
    It 'never throws when the restore fails, and reports success with a warning (disk may already have changed)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second' | Out-Null
            Mock Restore-GenAIGitTree { throw 'corrupt object' }
            { Restore-GenAIMemoryPrevious -Root $R } | Should -Not -Throw
            $res = Restore-GenAIMemoryPrevious -Root $R
            # Restore-GenAIGitTree writes blobs before the index (Private/GenAIGitCheckout.ps1), so a
            # throw from the call itself - not just from what follows it - may already have changed
            # disk. This is reported as success-with-a-warning, never Undone=$false.
            $res.Undone | Should -BeTrue
            $res.Reason | Should -Match 'restore may be incomplete'
        }
    }

    # --- Fix round 1: uncommitted-content safety net -------------------------------------------

    It 'checkpoints an uncommitted hand edit and a hand-created file before reverting, so neither is an unrecoverable loss' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)' | Out-Null

            # Hand-edit the already-committed 'first' fact directly on disk (never goes through
            # Save-GenAIMemory / Save-GenAIMemoryHistoryPoint).
            $p1 = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            $original = Get-Content -LiteralPath $p1 -Raw
            Set-Content -LiteralPath $p1 -Value ($original -replace 'ORIGINAL', 'HAND-EDITED-BY-USER') -NoNewline -Encoding UTF8

            # Hand-create a brand-new fact file directly on disk, also never committed.
            $handmade = Join-Path (Split-Path $p1 -Parent) 'handmade.md'
            Set-Content -LiteralPath $handmade -Value "---`nname: handmade`ntype: project`nsource: human`n---`nBODY" -NoNewline -Encoding UTF8

            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeTrue
            [string]$res.Checkpoint | Should -Not -BeNullOrEmpty

            # Recoverable: the checkpoint commit the undo took FIRST still has both, reachable from
            # the log even though the undo itself reverted past them on disk.
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            $log = @(Get-GenAIGitLog -RepoPath $repo)
            $cp = $log | Where-Object { $_.Message -match 'genai-undo-checkpoint' } | Select-Object -First 1
            $cp | Should -Not -BeNullOrEmpty

            Restore-GenAIGitTree -RepoPath $repo -Id $cp.Id | Out-Null
            (Get-Content -LiteralPath $p1 -Raw) | Should -Match 'HAND-EDITED-BY-USER'
            Test-Path -LiteralPath $handmade | Should -BeTrue
        }
    }

    It 'reverts the last real change, not the checkpoint it just took' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p2 = Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'

            # Dirty edit unrelated to 'second', made AFTER 'second' was committed.
            $p1 = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Set-Content -LiteralPath $p1 -Value 'garbage-hand-edit' -NoNewline -Encoding UTF8

            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeTrue
            $res.Subject | Should -Match '^remember: second'
            Test-Path -LiteralPath $p2 | Should -BeFalse
        }
    }

    It 'refuses to undo when POWERGENAI_NO_MEMORY_GIT disables history' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second' | Out-Null
            $env:POWERGENAI_NO_MEMORY_GIT = '1'
            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeFalse
            $res.Reason | Should -Match 'disabled'
        }
    }

    It 'keeps the undo subject bounded across repeated toggles instead of nesting unboundedly' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)' | Out-Null
            1..6 | ForEach-Object {
                $res = Restore-GenAIMemoryPrevious -Root $R
                $res.Undone | Should -BeTrue
                $res.Subject.Length | Should -BeLessOrEqual 100
            }
        }
    }

    # --- Fix round 2: post-restore branches are success-with-warning, empty-tree boundary, and
    #     checkpoint-at-HEAD -------------------------------------------------------------------

    It 'reports success with a warning (not failure) when the prune cannot remove a leftover file, and the cache still matches disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # Reviewer's exact repro: a SINGLE commit that both edits the existing fact
            # (ORIGINAL -> CHANGED) and adds a new one.
            $mChanged = @{ Name = 'first'; Description = 'CHANGED-DESC'; Type = 'project'; Triggers = @()
                           Source = 'human'; Created = 'c'; Updated = 'u2'; Body = 'CHANGED' }
            Save-GenAIMemory -Memory $mChanged -Scope workspace -WorkingDir 'wd' -Root $R -NoHistory | Out-Null
            $mBeta = @{ Name = 'beta'; Description = 'd'; Type = 'project'; Triggers = @()
                        Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'BETA' }
            $pBeta = Save-GenAIMemory -Memory $mBeta -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'edit first + add beta (workspace, human)'

            $p1 = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            (Get-Content -LiteralPath $p1 -Raw) | Should -Match 'CHANGED'
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'CHANGED-DESC'

            # Simulate a locked/AV-held file: the prune's Remove-Item silently no-ops.
            Mock Remove-Item { }
            $res = Restore-GenAIMemoryPrevious -Root $R

            # The revert already touched disk (first.md is back to ORIGINAL) even though the prune
            # could not remove beta.md - this must be reported as success-with-a-warning, never a
            # false failure, and the cache must be refreshed to match.
            $res.Undone | Should -BeTrue
            $res.Reason | Should -Match 'prune incomplete'
            (Get-Content -LiteralPath $p1 -Raw) | Should -Match 'ORIGINAL'
            Test-Path -LiteralPath $pBeta | Should -BeTrue
            $script:GenAIMemoryIndex | Should -Not -Match 'CHANGED-DESC'
        }
    }

    It 'reports success with a warning (not failure) when the undo commit itself fails to land' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p2 = Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Mock Save-GenAIMemoryHistoryPoint -ParameterFilter { $Message -like 'undo:*' } -MockWith { '' }
            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeTrue
            $res.Reason | Should -Match 'could not be committed'
            # The restore + prune already happened, whether or not the commit landed.
            Test-Path -LiteralPath $p2 | Should -BeFalse
        }
    }

    It 'reports success with a warning (not failure) when only the cache refresh fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p2 = Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Mock Import-GenAIMemoryStore { throw 'index corrupt' }
            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeTrue
            $res.Reason | Should -Match 'cache'
            # The disk change is durable even though the cache refresh failed.
            Test-Path -LiteralPath $p2 | Should -BeFalse
        }
    }

    It 'undoes past a delete-everything (empty tree) boundary without the engine binder crash' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # Reviewer's exact repro: commit a single fact (done in BeforeEach); hand-delete it and
            # commit (producing a genuinely empty tree); commit a new fact; then undo.
            $p1 = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Remove-Item -LiteralPath $p1 -Force
            Save-GenAIMemoryHistoryPoint -Message 'rm: first (workspace, human)' -Root $R | Out-Null

            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p2 = Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'

            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeTrue
            $res.Reason | Should -BeNullOrEmpty
            Test-Path -LiteralPath $p2 | Should -BeFalse
            Test-Path -LiteralPath $p1 | Should -BeFalse
        }
    }

    It 'does not target a stale checkpoint left at HEAD by a previous failed attempt' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p2 = Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'

            # Uncommitted hand edit, so the first undo attempt must take a checkpoint.
            $p1 = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Set-Content -LiteralPath $p1 -Value 'hand-edited-content' -NoNewline -Encoding UTF8

            # Force the undo's OWN commit (not the checkpoint) to fail, leaving HEAD at the checkpoint.
            # The checkpoint commit must still REALLY land, so every other call falls through to the
            # real function. Pester 6 no longer does that for us: a call matching no -ParameterFilter
            # with no default mock THROWS instead of invoking the original command, so the default
            # mock below is load-bearing. The real function is captured before Mock shadows the name,
            # into module script scope so the mock body (which runs in module scope) can see it.
            $script:realSaveHistoryPoint = ${function:Save-GenAIMemoryHistoryPoint}
            Mock Save-GenAIMemoryHistoryPoint -MockWith { & $script:realSaveHistoryPoint @PesterBoundParameters }
            Mock Save-GenAIMemoryHistoryPoint -ParameterFilter { $Message -like 'undo:*' } -MockWith { '' }
            $first = Restore-GenAIMemoryPrevious -Root $R
            $first.Undone | Should -BeTrue
            [string]$first.Checkpoint | Should -Not -BeNullOrEmpty
            $first.Reason | Should -Match 'could not be committed'

            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            (Get-GenAIGitLog -RepoPath $repo)[0].Message | Should -Match 'genai-undo-checkpoint'

            # A real second attempt (no mock) must skip that stale checkpoint and target the user's
            # actual last change, not the checkpoint itself.
            $second = Restore-GenAIMemoryPrevious -Root $R
            $second.Undone | Should -BeTrue
            $second.Subject | Should -Match '^remember: second'
            Test-Path -LiteralPath $p2 | Should -BeFalse
        }
    }

    # --- Fix round 3: one resolver for the confirm prompt and the action; the restore call itself
    #     is inside the warnings region ----------------------------------------------------------

    It 'names the same commit for the confirm-prompt peek and for what actually gets reverted, even with a stale checkpoint at HEAD' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p2 = Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'

            # Leave a stale checkpoint at HEAD directly (as if a previous undo attempt checkpointed
            # successfully but then failed further down) - a real content change plus the exact
            # message the checkpoint step itself uses, so no mock is needed for this test.
            $p1 = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Set-Content -LiteralPath $p1 -Value 'stale-checkpoint-content' -NoNewline -Encoding UTF8
            Save-GenAIMemoryHistoryPoint -Message (Get-GenAIMemoryUndoCheckpointMessage) -Root $R | Out-Null
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            (Get-GenAIGitLog -RepoPath $repo)[0].Message | Should -Match 'genai-undo-checkpoint'

            # The SAME resolver the /memory undo confirm prompt calls must name the real change
            # ('second'), not the checkpoint sitting at HEAD.
            $peek = Resolve-GenAIMemoryUndoTarget -Root $R
            $peek.Ok | Should -BeTrue
            $peek.Subject | Should -Match '^remember: second'

            # And the actual revert must agree with that peek exactly.
            $res = Restore-GenAIMemoryPrevious -Root $R
            $res.Undone | Should -BeTrue
            $res.Subject | Should -Be $peek.Subject
            Test-Path -LiteralPath $p2 | Should -BeFalse
        }
    }

    # --- Final review, IMPORTANT 2: the confirm gate must state its real scope ------------------

    It 'reports EVERY file the revert would touch, including a hand edit swept into the same commit' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # The reviewer's scenario. Save-GenAIMemoryHistoryPoint syncs the WHOLE store on every
            # mutation (deliberately - otherwise a hand edit sits uncommitted forever and the next
            # undo silently reverts it). So a hand edit made since the last commit rides along in the
            # next 'remember:' commit, and undoing that commit reverts the hand edit too. Nothing is
            # lost, but the gate said "About to revert: remember: unrelated" and reverted two files.
            $keeperPath = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            $orig = Get-Content -LiteralPath $keeperPath -Raw
            Set-Content -LiteralPath $keeperPath -Value ($orig -replace 'ORIGINAL', 'MY-IMPORTANT-HAND-EDIT') -NoNewline -Encoding UTF8

            $m2 = @{ Name = 'unrelated'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: unrelated (workspace, human)' | Out-Null

            $peek = Resolve-GenAIMemoryUndoTarget -Root $R
            $peek.Ok | Should -BeTrue
            $peek.Subject | Should -Match '^remember: unrelated'
            @($peek.Files).Count | Should -Be 2 -Because 'the commit swept in the hand edit as well as the new fact'
            ($peek.Files -join ' ') | Should -Match 'first\.md'
            ($peek.Files -join ' ') | Should -Match 'unrelated\.md'

            # And the report is true: reverting really does put the hand edit back to ORIGINAL.
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            (Get-Content -LiteralPath $keeperPath -Raw) | Should -Match 'ORIGINAL'
            (Get-Content -LiteralPath $keeperPath -Raw) | Should -Not -Match 'MY-IMPORTANT-HAND-EDIT'
        }
    }
    It 'names exactly the one file a single-fact change touches' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)' | Out-Null
            $peek = Resolve-GenAIMemoryUndoTarget -Root $R
            @($peek.Files).Count | Should -Be 1
            $peek.Files[0] | Should -Match 'second\.md$'
        }
    }
    It 'reports a deletion as an affected file too' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Remove-Item -LiteralPath $p -Force
            Save-GenAIMemoryHistoryPoint -Message 'rm: first (workspace, human)' -Root $R | Out-Null
            $peek = Resolve-GenAIMemoryUndoTarget -Root $R
            @($peek.Files).Count | Should -Be 1
            $peek.Files[0] | Should -Match 'first\.md$'
        }
    }
    It 'yields an empty (unknown) file list rather than throwing when the trees cannot be read' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m2 = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                     Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m2 -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)' | Out-Null
            Mock Expand-GenAIGitTree { throw 'corrupt tree' }
            $peek = Resolve-GenAIMemoryUndoTarget -Root $R
            # Still resolvable - a broken scope report must not disable undo itself.
            $peek.Ok | Should -BeTrue
            @($peek.Files).Count | Should -Be 0
        }
    }

    It 'reports success with a warning (not failure) when the index write fails mid-restore, and the cache reflects the partial disk change' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'first'; Description = 'CHANGED-DESC'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u2'; Body = 'CHANGED' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'update: first' | Out-Null
            $p1 = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            (Get-Content -LiteralPath $p1 -Raw) | Should -Match 'CHANGED'
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'CHANGED-DESC'

            # Restore-GenAIGitTree (Private/GenAIGitCheckout.ps1) writes every blob to disk BEFORE
            # writing the index - mocking the index write simulates exactly that mid-restore failure:
            # real content already rewritten, but the call that would have made it "official" never
            # completes.
            Mock Write-GenAIGitIndex { throw 'disk full' }
            $res = Restore-GenAIMemoryPrevious -Root $R

            $res.Undone | Should -BeTrue
            $res.Reason | Should -Match 'restore may be incomplete'
            $res.Reason | Should -Match '/memory list'

            # Disk was already rewritten by the blob-write phase, even though the index write (and
            # therefore the prune/commit that follow it) never got a chance to run.
            (Get-Content -LiteralPath $p1 -Raw) | Should -Match 'ORIGINAL'

            # The cache was refreshed to match that partial disk state, not left stale.
            $script:GenAIMemoryIndex | Should -Not -Match 'CHANGED-DESC'
        }
    }
}

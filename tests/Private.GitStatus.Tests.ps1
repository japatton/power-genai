BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Get-GenAIGitStatus (engine-only)' {
    It 'classifies staged-added, untracked, and committed-then-modified' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'committed.txt'), 'v1')
            Add-GenAIGitFile -RepoPath $repo -Path 'committed.txt'
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            New-GenAIGitCommit -RepoPath $repo -Message 'init' -Name 'A' -Email 'a@x' -Date $date | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'committed.txt'), 'v2-changed')   # unstaged modify
            [System.IO.File]::WriteAllText((Join-Path $repo 'staged.txt'), 'new')
            Add-GenAIGitFile -RepoPath $repo -Path 'staged.txt'                               # staged add
            [System.IO.File]::WriteAllText((Join-Path $repo 'untracked.txt'), 'free')         # untracked
            $st = Get-GenAIGitStatus -RepoPath $repo
            ($st.Staged | Where-Object Path -eq 'staged.txt').State | Should -Be 'added'
            ($st.Unstaged | Where-Object Path -eq 'committed.txt').State | Should -Be 'modified'
            $st.Untracked | Should -Contain 'untracked.txt'
        }
    }
}

Describe 'Get-GenAIGitStatus matches git status --porcelain' -Skip:(-not $HasGit) {
    It 'agrees with git on a mixed working tree (incl. ignored)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            Set-Content (Join-Path $repo '.gitignore') '*.log'
            Set-Content (Join-Path $repo 'tracked.txt') 'one'
            git -C $repo add -A ; git -C $repo commit -qm first
            Set-Content (Join-Path $repo 'tracked.txt') 'two'      # modified (unstaged)
            Set-Content (Join-Path $repo 'fresh.txt') 'new'        # untracked
            Set-Content (Join-Path $repo 'noise.log') 'ignored'    # ignored -> NOT untracked
            $st = Get-GenAIGitStatus -RepoPath $repo
            # git porcelain: ' M tracked.txt' and '?? fresh.txt'; noise.log absent
            $untracked = @($st.Untracked)
            $untracked | Should -Contain 'fresh.txt'
            $untracked | Should -Not -Contain 'noise.log'
            ($st.Unstaged | Where-Object Path -eq 'tracked.txt').State | Should -Be 'modified'
        }
    }
}

Describe 'Test-GenAIGitIndexEntryFresh' {
    BeforeAll {
        $script:Epoch = [datetime]::UnixEpoch
        $script:FileTime = $script:Epoch.AddSeconds(1700000000).AddTicks(1234567)     # .1234567 s
        $script:Fresh = @{
            EntrySize = 10; EntryMtimeSec = 1700000000; EntryMtimeNsec = 123456700
            FileLength = 10; FileMtimeUtc = $script:FileTime; IndexMtimeUtc = $script:Epoch.AddSeconds(1700000005)
        }
    }
    It 'trusts an entry whose size and mtime match and that is older than the index' {
        InModuleScope PowerGenAI -Parameters @{ A = $script:Fresh } { param($A) Test-GenAIGitIndexEntryFresh @A | Should -BeTrue }
    }
    It 'trusts a matching entry whose index recorded no sub-second part' {
        InModuleScope PowerGenAI -Parameters @{ A = $script:Fresh } {
            param($A) $b = $A.Clone(); $b.EntryMtimeNsec = 0
            Test-GenAIGitIndexEntryFresh @b | Should -BeTrue
        }
    }
    It 'does not trust <Name>' -ForEach @(
        @{ Name = 'a different size'; Key = 'FileLength'; Value = 11 }
        @{ Name = 'a different second'; Key = 'EntryMtimeSec'; Value = 1699999999 }
        @{ Name = 'a different sub-second'; Key = 'EntryMtimeNsec'; Value = 123456800 }
        @{ Name = 'an entry with no stat data (written by this engine)'; Key = 'EntryMtimeSec'; Value = 0 }
        @{ Name = 'a file written in the same second as the index (racily clean)'; Key = 'IndexMtimeUtc'; Value = [datetime]::UnixEpoch.AddSeconds(1700000000).AddMilliseconds(900) }
        @{ Name = 'a file newer than the index'; Key = 'IndexMtimeUtc'; Value = [datetime]::UnixEpoch.AddSeconds(1699999990) }
    ) {
        InModuleScope PowerGenAI -Parameters @{ A = $script:Fresh; Key = $Key; Value = $Value } {
            param($A, $Key, $Value) $b = $A.Clone(); $b[$Key] = $Value
            Test-GenAIGitIndexEntryFresh @b | Should -BeFalse
        }
    }
}

Describe 'Get-GenAIGitStatus skips hashing files the index proves unchanged' -Skip:(-not $HasGit) {
    BeforeEach {
        $script:Repo = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Repo -Force | Out-Null
        git -C $script:Repo init -q
        git -C $script:Repo config user.email 'a@x' ; git -C $script:Repo config user.name 'A'
        [System.IO.File]::WriteAllText((Join-Path $script:Repo 'old.txt'), 'unchanged')
        [System.IO.File]::WriteAllText((Join-Path $script:Repo 'edit.txt'), 'before')
        # Backdate both files so they are older than the index git is about to write - otherwise
        # they are racily clean and (correctly) hashed, and this test would prove nothing.
        $past = [datetime]::UtcNow.AddMinutes(-10)
        [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:Repo 'old.txt'), $past)
        [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:Repo 'edit.txt'), $past)
        git -C $script:Repo add -A ; git -C $script:Repo commit -qm first
    }
    It 'reads nothing for a clean tree, and still reports it clean' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            Mock Get-GenAIGitObjectId { throw 'a clean, non-racy file must not be hashed' } -ParameterFilter { $Type -eq 'blob' }
            $real = ${function:Get-GenAIGitObjectId}
            Mock Get-GenAIGitObjectId { & $real @PesterBoundParameters }
            $st = Get-GenAIGitStatus -RepoPath $Repo
            @($st.Unstaged).Count | Should -Be 0
            @($st.Staged).Count | Should -Be 0
            Should -Invoke Get-GenAIGitObjectId -Times 0 -Exactly -ParameterFilter { $Type -eq 'blob' }
        }
    }
    It 'hashes only the file that changed, and reports it modified' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            [System.IO.File]::WriteAllText((Join-Path $Repo 'edit.txt'), 'after!')          # same length, new mtime
            $real = ${function:Get-GenAIGitObjectId}
            Mock Get-GenAIGitObjectId { & $real @PesterBoundParameters }
            $st = Get-GenAIGitStatus -RepoPath $Repo
            @($st.Unstaged | ForEach-Object { "$($_.State) $($_.Path)" }) | Should -Be @('modified edit.txt')
            Should -Invoke Get-GenAIGitObjectId -Times 1 -Exactly -ParameterFilter { $Type -eq 'blob' }
        }
    }
    It 'a touched file with identical content is hashed and found clean' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            [System.IO.File]::SetLastWriteTimeUtc((Join-Path $Repo 'old.txt'), [datetime]::UtcNow.AddMinutes(-3))
            @((Get-GenAIGitStatus -RepoPath $Repo).Unstaged).Count | Should -Be 0
        }
    }
    It 'a deleted tracked file is still reported deleted' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            [System.IO.File]::Delete((Join-Path $Repo 'old.txt'))
            @((Get-GenAIGitStatus -RepoPath $Repo).Unstaged | ForEach-Object { "$($_.State) $($_.Path)" }) | Should -Be @('deleted old.txt')
        }
    }
}

Describe 'Get-GenAIGitStatus on an index this engine wrote (no stat data)' {
    It 'still detects a same-size edit by content' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            $f = Join-Path $repo 'a.txt'
            [System.IO.File]::WriteAllText($f, 'aaaa')
            $stamp = [System.IO.File]::GetLastWriteTimeUtc($f)
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            [System.IO.File]::WriteAllText($f, 'bbbb')
            [System.IO.File]::SetLastWriteTimeUtc($f, $stamp)                              # same size AND same mtime
            @((Get-GenAIGitStatus -RepoPath $repo).Unstaged | ForEach-Object { "$($_.State) $($_.Path)" }) | Should -Be @('modified a.txt')
        }
    }
}

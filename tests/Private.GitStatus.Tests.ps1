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

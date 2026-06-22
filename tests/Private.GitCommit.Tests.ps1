BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'New-GenAIGitCommit' {
    It 'creates a root commit whose content hashes to its id and advances HEAD' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $id = New-GenAIGitCommit -RepoPath $repo -Message 'first' -Name 'A' -Email 'a@x' -Date $date
            $o = Get-GenAIGitObject -RepoPath $repo -Id $id
            $o.Type | Should -Be 'commit'
            (Get-GenAIGitObjectId -Type 'commit' -Content $o.Content) | Should -Be $id
            (Get-GenAIGitHead -RepoPath $repo).Id | Should -Be $id
            @(Get-GenAIGitLog -RepoPath $repo).Id | Should -Contain $id
        }
    }
    It 'sets the parent of a second commit to the first' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'one')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $d1 = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $c1 = New-GenAIGitCommit -RepoPath $repo -Message 'one' -Name 'A' -Email 'a@x' -Date $d1
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'two')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $d2 = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000100).ToOffset([TimeSpan]::Zero)
            $c2 = New-GenAIGitCommit -RepoPath $repo -Message 'two' -Name 'A' -Email 'a@x' -Date $d2
            $commit = ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $repo -Id $c2).Content
            @($commit.Parents) | Should -Be @($c1)
        }
    }
}

Describe 'New-GenAIGitCommit cross-checks with git' -Skip:(-not $HasGit) {
    It 'produces a commit git reads, with a clean status afterwards' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello`n")
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'sub\b.txt'), "beta`n")
            Add-GenAIGitFile -RepoPath $repo -Path @('a.txt', 'sub/b.txt')
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $id = New-GenAIGitCommit -RepoPath $repo -Message 'engine commit' -Name 'A' -Email 'a@x' -Date $date
            (git -C $repo cat-file -t $id).Trim() | Should -Be 'commit'
            (git -C $repo log --format='%s') | Should -Contain 'engine commit'
            git -C $repo fsck *>$null; $LASTEXITCODE | Should -Be 0
            (git -C $repo status --porcelain) | Should -BeNullOrEmpty
        }
    }
}

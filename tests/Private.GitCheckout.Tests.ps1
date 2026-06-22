BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Restore-GenAIGitTree' {
    It 'restores a modified file back to its committed content' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "original`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $c = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' -Date $date
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'CLOBBERED')
            Restore-GenAIGitTree -RepoPath $repo -Id $c
            [System.IO.File]::ReadAllText((Join-Path $repo 'a.txt')) | Should -Be "original`n"
        }
    }
}

Describe 'Restore-GenAIGitTree leaves a clean git status' -Skip:(-not $HasGit) {
    It 'restores a nested tree git sees as clean' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "A`n")
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'sub\b.txt'), "B`n")
            Add-GenAIGitFile -RepoPath $repo -Path @('a.txt', 'sub/b.txt')
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $c = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' -Date $date
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'changed')
            Restore-GenAIGitTree -RepoPath $repo -Id $c
            (git -C $repo status --porcelain) | Should -BeNullOrEmpty
        }
    }
}

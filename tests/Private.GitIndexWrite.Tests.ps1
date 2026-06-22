BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Write-GenAIGitIndex round-trip (no git)' {
    It 'writes entries that read back identically' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force | Out-Null
            $entries = @(
                [pscustomobject]@{ Path = 'sub/b.txt'; Mode = '100644'; Id = ('1' * 40); Size = 14 }
                [pscustomobject]@{ Path = 'a.txt';     Mode = '100644'; Id = ('2' * 40); Size = 5 }
            )
            Write-GenAIGitIndex -RepoPath $repo -Entries $entries
            $read = @(Read-GenAIGitIndex -RepoPath $repo)
            $read.Count | Should -Be 2
            # sorted by path ordinal: 'a.txt' before 'sub/b.txt'
            $read[0].Path | Should -Be 'a.txt'
            $read[0].Id | Should -Be ('2' * 40)
            $read[0].Size | Should -Be 5
            $read[1].Path | Should -Be 'sub/b.txt'
            $read[1].Mode | Should -Be '100644'
        }
    }
}

Describe 'Write-GenAIGitIndex cross-checks with git' -Skip:(-not $HasGit) {
    It 'writes an index git ls-files can read' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            Set-Content (Join-Path $repo 'a.txt') 'alpha'
            $blob = git -C $repo hash-object -w (Join-Path $repo 'a.txt')
            $entries = @([pscustomobject]@{ Path = 'a.txt'; Mode = '100644'; Id = $blob.Trim(); Size = 5 })
            Write-GenAIGitIndex -RepoPath $repo -Entries $entries
            (git -C $repo ls-files) | Should -Contain 'a.txt'
            (git -C $repo ls-files --stage) | Should -Match "100644 $($blob.Trim()) 0\s+a\.txt"
        }
    }
}

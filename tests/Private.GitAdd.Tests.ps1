BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Add-GenAIGitFile' {
    It 'stages a working file as a blob + index entry' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $entries = @(Read-GenAIGitIndex -RepoPath $repo)
            $entries.Count | Should -Be 1
            $entries[0].Path | Should -Be 'a.txt'
            $entries[0].Mode | Should -Be '100644'
            $entries[0].Id | Should -Be 'ce013625030ba8dba906f756967f9e9ca394464a'
            (Test-Path (Join-Path $repo '.git\objects\ce\013625030ba8dba906f756967f9e9ca394464a')) | Should -BeTrue
        }
    }
    It 'preserves earlier entries when adding another file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'aaa')
            [System.IO.File]::WriteAllText((Join-Path $repo 'b.txt'), 'bbb')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Add-GenAIGitFile -RepoPath $repo -Path 'b.txt'
            (@(Read-GenAIGitIndex -RepoPath $repo).Path | Sort-Object) | Should -Be @('a.txt', 'b.txt')
        }
    }
}

Describe 'Add-GenAIGitFile cross-checks with git' -Skip:(-not $HasGit) {
    It 'stages a file git status sees, with git-identical blob id' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello world`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $gitId = (git -C $repo hash-object (Join-Path $repo 'a.txt')).Trim()
            (@(Read-GenAIGitIndex -RepoPath $repo)[0].Id) | Should -Be $gitId
            (git -C $repo status --porcelain) | Should -Match 'A  a\.txt'
        }
    }
}

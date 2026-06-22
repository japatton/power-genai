BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'ConvertTo-GenAIGitTree' {
    It 'builds the empty tree id for no entries' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $repo '.git\objects') -Force | Out-Null
            ConvertTo-GenAIGitTree -RepoPath $repo -Entries @() | Should -Be '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
        }
    }
}

Describe 'ConvertTo-GenAIGitTree matches git write-tree' -Skip:(-not $HasGit) {
    It 'produces the same root tree id as git for nested paths with tricky sort' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            # 'sub.txt' must sort before subtree 'sub/' ('.'=0x2E < '/'=0x2F) — exercises git tree sort
            Set-Content (Join-Path $repo 'a.txt') 'alpha'
            Set-Content (Join-Path $repo 'sub.txt') 'subfile'
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            Set-Content (Join-Path $repo 'sub\b.txt') 'beta'
            Set-Content (Join-Path $repo 'sub\c.txt') 'gamma'
            git -C $repo add -A
            $gitTree = (git -C $repo write-tree).Trim()
            $entries = @(Read-GenAIGitIndex -RepoPath $repo)
            ConvertTo-GenAIGitTree -RepoPath $repo -Entries $entries | Should -Be $gitTree
        }
    }
}

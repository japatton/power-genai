BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Read-GenAIGitIndex' {
    It 'returns @() when there is no index' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force | Out-Null
            @(Read-GenAIGitIndex -RepoPath $repo).Count | Should -Be 0
        }
    }
}

Describe 'Read-GenAIGitIndex cross-checks with git' -Skip:(-not $HasGit) {
    It 'parses a git-written index matching git ls-files --stage' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            Set-Content (Join-Path $repo 'a.txt') 'alpha'
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            Set-Content (Join-Path $repo 'sub\b.txt') 'beta beta beta'
            git -C $repo add -A
            # git ls-files --stage -> "<mode> <sha> <stage>\t<path>"
            $expected = @{}
            foreach ($line in (git -C $repo ls-files --stage)) {
                if ($line -match '^(\d+)\s+([0-9a-f]{40})\s+(\d)\t(.+)$') {
                    $expected[$Matches[4]] = @{ Mode = $Matches[1]; Id = $Matches[2]; Stage = [int]$Matches[3] }
                }
            }
            $entries = @(Read-GenAIGitIndex -RepoPath $repo)
            $entries.Count | Should -Be $expected.Count
            foreach ($e in $entries) {
                $exp = $expected[$e.Path]
                $exp | Should -Not -BeNullOrEmpty
                $e.Mode | Should -Be $exp.Mode
                $e.Id | Should -Be $exp.Id
                $e.Stage | Should -Be $exp.Stage
            }
        }
    }
}

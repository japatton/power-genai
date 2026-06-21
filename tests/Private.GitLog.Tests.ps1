BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitLog' {
    It 'walks a two-commit chain newest-first' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git\refs\heads') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $Root '.git\objects') -Force | Out-Null
            # Build a real loose object graph: blob -> tree -> c1 -> c2
            $blob = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes("hi`n"))
            $shaBytes = for ($i = 0; $i -lt 40; $i += 2) { [Convert]::ToByte($blob.Substring($i, 2), 16) }
            $treeContent = [System.Text.Encoding]::ASCII.GetBytes('100644 a.txt') + [byte]0 + [byte[]]$shaBytes
            $tree = Write-GenAIGitObject -RepoPath $Root -Type 'tree' -Content $treeContent
            $c1text = "tree $tree`nauthor A <a@x> 1700000000 +0000`ncommitter A <a@x> 1700000000 +0000`n`nfirst"
            $c1 = Write-GenAIGitObject -RepoPath $Root -Type 'commit' -Content ([System.Text.Encoding]::UTF8.GetBytes($c1text))
            $c2text = "tree $tree`nparent $c1`nauthor A <a@x> 1700000100 +0000`ncommitter A <a@x> 1700000100 +0000`n`nsecond"
            $c2 = Write-GenAIGitObject -RepoPath $Root -Type 'commit' -Content ([System.Text.Encoding]::UTF8.GetBytes($c2text))
            Set-Content -Path (Join-Path $Root '.git\refs\heads\main') -Value $c2 -NoNewline
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'

            $log = @(Get-GenAIGitLog -RepoPath $Root)
            $log.Count | Should -Be 2
            $log[0].Id | Should -Be $c2
            $log[0].Message | Should -Be 'second'
            $log[1].Id | Should -Be $c1
            $log[0].Date.ToUnixTimeSeconds() | Should -Be 1700000100
            @(Get-GenAIGitLog -RepoPath $Root -Max 1).Count | Should -Be 1
        }
    }
    It 'returns an empty array for an unborn branch' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git') -Force | Out-Null
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            @(Get-GenAIGitLog -RepoPath $Root).Count | Should -Be 0
        }
    }
}

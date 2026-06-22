BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Initialize-GenAIGitRepo' {
    It 'creates the .git scaffold with a symbolic HEAD' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            (Test-Path (Join-Path $repo '.git\objects')) | Should -BeTrue
            (Test-Path (Join-Path $repo '.git\refs\heads')) | Should -BeTrue
            (Get-Content -LiteralPath (Join-Path $repo '.git\HEAD') -Raw).Trim() | Should -Be 'ref: refs/heads/main'
        }
    }
    It 'is idempotent (does not clobber an existing HEAD)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            Set-Content -Path (Join-Path $repo '.git\HEAD') -Value 'ref: refs/heads/custom' -NoNewline
            Initialize-GenAIGitRepo -RepoPath $repo
            (Get-Content -LiteralPath (Join-Path $repo '.git\HEAD') -Raw).Trim() | Should -Be 'ref: refs/heads/custom'
        }
    }
}

Describe 'Initialize-GenAIGitRepo cross-checks with git' -Skip:(-not $HasGit) {
    It 'produces a repo real git accepts' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            (git -C $repo rev-parse --is-inside-work-tree 2>$null) | Should -Be 'true'
        }
    }
}

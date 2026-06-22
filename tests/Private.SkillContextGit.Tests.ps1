BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAISkillContext git collectors (engine-backed, session-scoped)' {
    It 'git-status reports the session repo via the engine (no git.exe)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'fresh.txt'), 'x')
            $out = Get-GenAISkillContext -Name 'git-status'
            $out | Should -Match 'fresh\.txt'
        }
    }
    It 'git-diff-staged shows staged changes from the session repo' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hi`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            (Get-GenAISkillContext -Name 'git-diff-staged') | Should -Match '\+hi'
        }
    }
    It 'returns empty for a non-repo session dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            (Get-GenAISkillContext -Name 'git-status') | Should -BeNullOrEmpty
        }
    }
}

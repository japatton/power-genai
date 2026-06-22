BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitStagedDiff' {
    It 'returns empty when nothing is staged' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            Get-GenAIGitStagedDiff -RepoPath $repo | Should -BeNullOrEmpty
        }
    }
    It 'shows an added file and a modification to a committed file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'tracked.txt'), "one`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'tracked.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'init' -Name 'A' -Email 'a@x' | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'tracked.txt'), "two`n")   # modify
            [System.IO.File]::WriteAllText((Join-Path $repo 'new.txt'), "fresh`n")     # add
            Add-GenAIGitFile -RepoPath $repo -Path @('tracked.txt', 'new.txt')
            $diff = Get-GenAIGitStagedDiff -RepoPath $repo
            $diff | Should -Match 'tracked\.txt'
            $diff | Should -Match '\+two'
            $diff | Should -Match 'new\.txt'
            $diff | Should -Match '\+fresh'
        }
    }
}

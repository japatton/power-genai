BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Expand-GenAIGitTree' {
    It 'flattens a committed tree to its blob paths (no git needed)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'sub\b.txt'), 'B')
            Add-GenAIGitFile -RepoPath $repo -Path @('a.txt', 'sub/b.txt')
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $commit = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' -Date $date
            $tree = (ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $repo -Id $commit).Content).Tree
            $flat = @(Expand-GenAIGitTree -RepoPath $repo -TreeId $tree)
            ($flat.Path | Sort-Object) | Should -Be @('a.txt', 'sub/b.txt')
            ($flat | Where-Object Path -eq 'sub/b.txt').Mode | Should -Be '100644'
        }
    }
    It 'returns zero entries for a genuinely empty tree, without throwing' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            $emptyTreeId = ConvertTo-GenAIGitTree -RepoPath $repo -Entries @()
            { Expand-GenAIGitTree -RepoPath $repo -TreeId $emptyTreeId } | Should -Not -Throw
            @(Expand-GenAIGitTree -RepoPath $repo -TreeId $emptyTreeId).Count | Should -Be 0
        }
    }
}

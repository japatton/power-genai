BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Test-GenAIGitRepo' {
    It 'reports a non-repo' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $Root -Force | Out-Null
            $v = Test-GenAIGitRepo -RepoPath $Root
            $v.IsRepo | Should -BeFalse
            $v.Supported | Should -BeFalse
            $v.Reason | Should -Match 'not a git repository'
        }
    }
    It 'reports a supported sha1 repo' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git') -Force | Out-Null
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            $v = Test-GenAIGitRepo -RepoPath $Root
            $v.IsRepo | Should -BeTrue
            $v.ObjectFormat | Should -Be 'sha1'
            $v.Supported | Should -BeTrue
        }
    }
    It 'reports a sha256 repo as unsupported' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git') -Force | Out-Null
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            Set-Content -Path (Join-Path $Root '.git\config') -Value "[extensions]`n`tobjectformat = sha256"
            $v = Test-GenAIGitRepo -RepoPath $Root
            $v.IsRepo | Should -BeTrue
            $v.ObjectFormat | Should -Be 'sha256'
            $v.Supported | Should -BeFalse
            $v.Reason | Should -Match 'sha256'
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Refs' {
    BeforeEach {
        $script:RepoRoot = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:RepoRoot '.git\refs\heads') -Force | Out-Null
    }
    It 'reads a loose branch ref' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = '1234567890123456789012345678901234567890'
            Set-Content -Path (Join-Path $Root '.git\refs\heads\main') -Value $id -NoNewline
            Get-GenAIGitRef -RepoPath $Root -Name 'refs/heads/main' | Should -Be $id
        }
    }
    It 'falls back to packed-refs when no loose ref exists' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = 'abcabcabcabcabcabcabcabcabcabcabcabcabca'
            $packed = "# pack-refs with: peeled fully-peeled sorted`n$id refs/heads/dev`n^deadbeef..."
            Set-Content -Path (Join-Path $Root '.git\packed-refs') -Value $packed
            Get-GenAIGitRef -RepoPath $Root -Name 'refs/heads/dev' | Should -Be $id
        }
    }
    It 'returns $null for a missing ref' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            Get-GenAIGitRef -RepoPath $Root -Name 'refs/heads/nope' | Should -BeNullOrEmpty
        }
    }
    It 'reads a symbolic HEAD and resolves it' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = '1111111111111111111111111111111111111111'
            Set-Content -Path (Join-Path $Root '.git\refs\heads\main') -Value $id -NoNewline
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            $h = Get-GenAIGitHead -RepoPath $Root
            $h.Symbolic | Should -BeTrue
            $h.Ref | Should -Be 'refs/heads/main'
            $h.Id | Should -Be $id
        }
    }
    It 'reads a detached HEAD' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = '2222222222222222222222222222222222222222'
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value $id
            $h = Get-GenAIGitHead -RepoPath $Root
            $h.Symbolic | Should -BeFalse
            $h.Id | Should -Be $id
        }
    }
    It 'reports an unborn branch (symbolic HEAD, no ref file) with a null id' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            $h = Get-GenAIGitHead -RepoPath $Root
            $h.Symbolic | Should -BeTrue
            $h.Id | Should -BeNullOrEmpty
        }
    }
}

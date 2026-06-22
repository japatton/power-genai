BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitDirtyState' {
    It 'true when the repo has changes, cached within 30s' {
        InModuleScope PowerGenAI {
            $script:genAIGitDirtyCache = @{}
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Staged = @(); Unstaged = @(@{Path='a'}); Untracked = @() } }
            (Get-GenAIGitDirtyState -RepoPath 'C:\r') | Should -BeTrue
            (Get-GenAIGitDirtyState -RepoPath 'C:\r') | Should -BeTrue
            Should -Invoke Get-GenAIGitStatus -Times 1 -Exactly
        }
    }
    It 'false for a non-repo' {
        InModuleScope PowerGenAI {
            $script:genAIGitDirtyCache = @{}
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            (Get-GenAIGitDirtyState -RepoPath 'C:\x') | Should -BeFalse
        }
    }
}

Describe 'Format-GenAISessionSidebar dirty dot' {
    It 'renders a dot for a dirty session' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'proj'; Pinned = $false; Active = $true; Dirty = $true })
            $rows = Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 28 -Height 6
            ($rows | ForEach-Object Text) -join "`n" | Should -Match ([char]0x25CF)
        }
    }
    It 'no dot for a clean session' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'proj'; Pinned = $false; Active = $true; Dirty = $false })
            $rows = Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 28 -Height 6
            ($rows | ForEach-Object Text) -join "`n" | Should -Not -Match ([char]0x25CF)
        }
    }
}

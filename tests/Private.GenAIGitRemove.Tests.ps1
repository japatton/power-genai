BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Remove-GenAIGitFile' {
    BeforeEach {
        $script:repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:repo -Force | Out-Null
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            Initialize-GenAIGitRepo -RepoPath $R
            'a' | Set-Content -LiteralPath (Join-Path $R 'a.md') -Encoding UTF8
            'b' | Set-Content -LiteralPath (Join-Path $R 'b.md') -Encoding UTF8
            Add-GenAIGitFile -RepoPath $R -Path @('a.md', 'b.md')
        }
    }

    It 'drops the named path from the index and leaves the others' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            Remove-GenAIGitFile -RepoPath $R -Path @('a.md')
            $paths = @(Read-GenAIGitIndex -RepoPath $R | ForEach-Object { $_.Path })
            $paths | Should -Not -Contain 'a.md'
            $paths | Should -Contain 'b.md'
        }
    }
    It 'is a no-op for a path that is not staged' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            { Remove-GenAIGitFile -RepoPath $R -Path @('never-existed.md') } | Should -Not -Throw
            @(Read-GenAIGitIndex -RepoPath $R).Count | Should -Be 2
        }
    }
    It 'accepts backslash-separated paths and matches the stored forward-slash form' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            New-Item -ItemType Directory -Path (Join-Path $R 'sub') -Force | Out-Null
            'c' | Set-Content -LiteralPath (Join-Path $R 'sub\c.md') -Encoding UTF8
            Add-GenAIGitFile -RepoPath $R -Path @('sub\c.md')
            Remove-GenAIGitFile -RepoPath $R -Path @('sub\c.md')
            @(Read-GenAIGitIndex -RepoPath $R | ForEach-Object { $_.Path }) | Should -Not -Contain 'sub/c.md'
        }
    }
    It 'produces a commit that no longer contains the removed file' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            New-GenAIGitCommit -RepoPath $R -Message 'both' | Out-Null
            Remove-Item -LiteralPath (Join-Path $R 'a.md') -Force
            Remove-GenAIGitFile -RepoPath $R -Path @('a.md')
            $id = New-GenAIGitCommit -RepoPath $R -Message 'drop a'
            Restore-GenAIGitTree -RepoPath $R -Id $id | Out-Null
            @(Read-GenAIGitIndex -RepoPath $R | ForEach-Object { $_.Path }) | Should -Be @('b.md')
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoGit = $env:POWERGENAI_NO_MEMORY_GIT
}
AfterAll {
    if ($null -eq $script:origNoGit) { Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_MEMORY_GIT = $script:origNoGit }
}

Describe 'Get-GenAIMemoryStoreFile' {
    # The single definition of "what the memory store owns". It used to be re-derived independently
    # in four places (the stager, the dirty check, the prune, the prune's verification). That set is
    # the ONLY thing keeping the un-versioned recall-stats sidecar out of git history - the
    # .gitignore is belt-and-braces, since staging is always explicit-path - so drift between the
    # stager's copy and the pruner's copy would silently break the sub-project's central invariant,
    # or have undo delete a file the stager never committed.
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
    }

    It 'returns repo-relative forward-slash paths, recursing into scope directories' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path (Join-Path $repo 'global') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo 'workspaces/wd') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $repo 'global/a.md') -Value 'A' -NoNewline
            Set-Content -LiteralPath (Join-Path $repo 'workspaces/wd/b.md') -Value 'B' -NoNewline

            $paths = @(Get-GenAIMemoryStoreFile -RepoPath $repo | ForEach-Object { $_.Path })
            $paths.Count | Should -Be 2
            $paths | Should -Contain 'global/a.md'
            $paths | Should -Contain 'workspaces/wd/b.md'
            $paths | Where-Object { $_ -match '\\' } | Should -BeNullOrEmpty
        }
    }
    It 'excludes everything that is not a fact file - the sidecar above all' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path (Join-Path $repo 'global') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $repo 'global/a.md') -Value 'A' -NoNewline
            Set-Content -LiteralPath (Join-Path $repo '.recall-stats.json') -Value '{}' -NoNewline
            Set-Content -LiteralPath (Join-Path $repo '.gitignore') -Value '.recall-stats.json' -NoNewline
            Set-Content -LiteralPath (Join-Path $repo 'notes.txt') -Value 'my own scratch' -NoNewline

            $paths = @(Get-GenAIMemoryStoreFile -RepoPath $repo | ForEach-Object { $_.Path })
            $paths | Should -Be @('global/a.md')
        }
    }
    It 'carries the absolute path and file name the prune and its verification need' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path (Join-Path $repo 'global') -Force | Out-Null
            $abs = Join-Path $repo 'global/a.md'
            Set-Content -LiteralPath $abs -Value 'A' -NoNewline
            $f = @(Get-GenAIMemoryStoreFile -RepoPath $repo)[0]
            (Resolve-Path -LiteralPath $f.FullName).Path | Should -Be (Resolve-Path -LiteralPath $abs).Path
            $f.Name | Should -Be 'a.md'
        }
    }
    It 'returns an empty set - not an error - for a repo that does not exist yet' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $missing = Join-Path $R 'nope'
            { Get-GenAIMemoryStoreFile -RepoPath $missing } | Should -Not -Throw
            @(Get-GenAIMemoryStoreFile -RepoPath $missing).Count | Should -Be 0
        }
    }
    It 'is the set the stager stages AND the set the pruner walks (they cannot drift)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'first'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'ORIGINAL' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: first (workspace, human)' | Out-Null

            # A sidecar exists on disk at commit time; it must be in neither set.
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            Set-Content -LiteralPath (Join-Path $repo '.recall-stats.json') -Value '{}' -NoNewline
            Save-GenAIMemoryHistoryPoint -Message 'remember: second (workspace, human)' -Root $R | Out-Null

            $owned = @(Get-GenAIMemoryStoreFile -RepoPath $repo | ForEach-Object { $_.Path })
            $tracked = @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { [string]$_.Path })
            $tracked | Should -Not -Contain '.recall-stats.json'
            ($tracked | Sort-Object) -join '|' | Should -Be (($owned | Sort-Object) -join '|')
        }
    }
}

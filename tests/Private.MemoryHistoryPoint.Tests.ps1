BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoGit = $env:POWERGENAI_NO_MEMORY_GIT
}
AfterAll {
    if ($null -eq $script:origNoGit) { Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_MEMORY_GIT = $script:origNoGit }
}

Describe 'Save-GenAIMemoryHistoryPoint' {
    BeforeEach {
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # Write the file DIRECTLY rather than through Save-GenAIMemory. Task 4 teaches
            # Save-GenAIMemory to commit, and if these fixtures went through it, every commit-count
            # assertion in this file would silently go off by one the moment Task 4 landed.
            $fact = @{
                Name = 'pester-pin'; Description = 'suite needs 5'; Type = 'project'
                Triggers = @('pester'); Source = 'human'
                Created = '2026-01-01T00:00:00'; Updated = '2026-01-01T00:00:00'; Body = 'ORIGINAL-BODY'
            }
            $p = Resolve-GenAIMemoryFilePath -Name 'pester-pin' -Scope workspace -WorkingDir 'wd' -Root $R
            New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force | Out-Null
            (ConvertTo-GenAIMemoryFile -Memory $fact) | Set-Content -LiteralPath $p -Encoding UTF8
        }
    }

    It 'commits the store and returns a sha' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $sha = Save-GenAIMemoryHistoryPoint -Message 'remember: pester-pin (workspace, human)' -Root $R
            $sha | Should -Match '^[0-9a-f]{40}$'
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            $log = @(Get-GenAIGitLog -RepoPath $repo)
            $log.Count | Should -Be 1
            $log[0].Message.Trim() | Should -Be 'remember: pester-pin (workspace, human)'
        }
    }
    It 'stages a hand-edited file the caller never mentioned' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemoryHistoryPoint -Message 'first' -Root $R | Out-Null
            $hand = Join-Path (Get-GenAIMemoryPath -Scope global -Root $R) 'hand-written.md'
            New-Item -ItemType Directory -Path (Split-Path $hand -Parent) -Force | Out-Null
            "---`nname: hand-written`ntype: user`nsource: human`n---`nBODY`n" | Set-Content -LiteralPath $hand -Encoding UTF8
            Save-GenAIMemoryHistoryPoint -Message 'second' -Root $R | Out-Null
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path }) | Should -Contain 'global/hand-written.md'
        }
    }
    It 'records a deletion, so the file is gone from the committed tree' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemoryHistoryPoint -Message 'first' -Root $R | Out-Null
            $p = Resolve-GenAIMemoryFilePath -Name 'pester-pin' -Scope workspace -WorkingDir 'wd' -Root $R
            Remove-Item -LiteralPath $p -Force
            Save-GenAIMemoryHistoryPoint -Message 'rm: pester-pin (workspace, human)' -Root $R | Out-Null
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path }) | Should -Not -Contain 'workspaces/wd/pester-pin.md'
        }
    }
    It 'NEVER stages the recall-stats sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $side = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.recall-stats.json'
            '{"a":1}' | Set-Content -LiteralPath $side -Encoding UTF8
            Save-GenAIMemoryHistoryPoint -Message 'first' -Root $R | Out-Null
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path }) | Should -Not -Contain '.recall-stats.json'
        }
    }
    It 'commits nothing and returns empty when POWERGENAI_NO_MEMORY_GIT is set' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $env:POWERGENAI_NO_MEMORY_GIT = '1'
            Save-GenAIMemoryHistoryPoint -Message 'nope' -Root $R | Should -BeNullOrEmpty
            Test-Path -LiteralPath (Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.git') | Should -BeFalse
        }
    }
    It 'never throws when the commit fails, and returns empty' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock New-GenAIGitCommit { throw 'objects unwritable' }
            { Save-GenAIMemoryHistoryPoint -Message 'boom' -Root $R } | Should -Not -Throw
            Save-GenAIMemoryHistoryPoint -Message 'boom' -Root $R | Should -BeNullOrEmpty
        }
    }
}

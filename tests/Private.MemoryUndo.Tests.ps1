BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Restore-GenAIMemoryPrevious' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'first'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'ORIGINAL' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: first (workspace, human)' | Out-Null
        }
    }

    It 'UNDOES A CREATION by deleting the file the restore leaves behind' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Test-Path -LiteralPath $p | Should -BeTrue
            $r = Restore-GenAIMemoryPrevious -Root $R
            $r.Undone | Should -BeTrue
            Test-Path -LiteralPath $p | Should -BeFalse
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'wd' | ForEach-Object { $_.Name }) | Should -Not -Contain 'second'
        }
    }
    It 'undoes an edit by restoring the previous body' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'first'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u2'; Body = 'CHANGED' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'update: first' | Out-Null
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            $back = @(Get-GenAIMemoryList -Root $R -WorkingDir 'wd' | Where-Object { $_.Name -eq 'first' })[0]
            $back.Body.Trim() | Should -Be 'ORIGINAL'
        }
    }
    It 'undoes a deletion by bringing the file back' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Remove-Item -LiteralPath $p -Force
            Save-GenAIMemoryHistoryPoint -Message 'rm: first (workspace, human)' -Root $R | Out-Null
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'refreshes the store cache so the prompt matches disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'ghost'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: ghost (workspace, human)' | Out-Null
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'ghost'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            $script:GenAIMemoryIndex | Should -Not -Match 'ghost'
        }
    }
    It 'is itself committed, so undo can be undone' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            (Get-GenAIMemoryHistory -Root $R)[0].Subject | Should -Match '^undo: revert'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'reports nothing to undo when there is a single commit' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $r = Restore-GenAIMemoryPrevious -Root $R
            $r.Undone | Should -BeFalse
            $r.Reason | Should -Match 'nothing to undo'
        }
    }
    It 'never throws when the restore fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second' | Out-Null
            Mock Restore-GenAIGitTree { throw 'corrupt object' }
            { Restore-GenAIMemoryPrevious -Root $R } | Should -Not -Throw
            (Restore-GenAIMemoryPrevious -Root $R).Undone | Should -BeFalse
        }
    }
}

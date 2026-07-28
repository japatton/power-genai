BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryHistory' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            foreach ($n in @('one', 'two', 'three')) {
                $m = @{ Name = $n; Description = 'd'; Type = 'project'; Triggers = @()
                        Source = 'human'; Created = 'c'; Updated = 'u'; Body = "B-$n" }
                Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote "remember: $n (workspace, human)" | Out-Null
            }
        }
    }

    It 'returns newest first with a short sha and the subject' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $h = @(Get-GenAIMemoryHistory -Root $R)
            $h.Count | Should -Be 3
            $h[0].Subject | Should -Match 'remember: three'
            $h[0].Short.Length | Should -Be 7
            $h[0].Id | Should -Match '^[0-9a-f]{40}$'
        }
    }
    It 'honours -Max' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            @(Get-GenAIMemoryHistory -Max 2 -Root $R).Count | Should -Be 2
        }
    }
    It 'returns an empty array and does not throw when there is no repo' {
        InModuleScope PowerGenAI {
            $empty = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            { Get-GenAIMemoryHistory -Root $empty } | Should -Not -Throw
            @(Get-GenAIMemoryHistory -Root $empty).Count | Should -Be 0
        }
    }
    It 'takes only the first line as the subject' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # Save-GenAIMemoryHistoryPoint no-ops (returns '' and commits nothing) when the tree is
            # unchanged from HEAD, so a real content change is required first - otherwise this
            # would just re-observe the BeforeEach's last commit ("remember: three ...") rather than
            # exercising the first-line-only subject behavior under test.
            $m = @{ Name = 'four'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B-four' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -NoHistory | Out-Null
            Save-GenAIMemoryHistoryPoint -Message "subject line`n`nbody line" -Root $R | Out-Null
            (Get-GenAIMemoryHistory -Root $R)[0].Subject | Should -Be 'subject line'
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITaskList' {
    It 'returns empty when there are no tasks' {
        InModuleScope PowerGenAI { @(Get-GenAITaskList -Root (Join-Path $TestDrive 'none')).Count | Should -Be 0 }
    }
    It 'sorts active status first, then by LastUsed descending' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'L'
            $old = New-GenAITaskRecord -Name 'oldtask' -Goal 'g' -WorkingDir 'C:\a' -Now '2026-06-01T00:00:00'
            Save-GenAITask -Task $old -Root $root
            $mid = New-GenAITaskRecord -Name 'midtask' -Goal 'g' -WorkingDir 'C:\b' -Now '2026-06-10T00:00:00'
            Save-GenAITask -Task $mid -Root $root
            $act = New-GenAITaskRecord -Name 'acttask' -Goal 'g' -WorkingDir 'C:\c' -Now '2026-06-05T00:00:00'
            $act.Status = 'active'
            Save-GenAITask -Task $act -Root $root
            $list = @(Get-GenAITaskList -Root $root)
            $list[0].Name | Should -Be 'acttask'   # active status first
            $list[1].Name | Should -Be 'midtask'   # then most-recent of the rest
            $list[2].Name | Should -Be 'oldtask'
        }
    }
    It 'sorts a garbage LastUsed to the bottom without throwing' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'H'
            Save-GenAITask -Task (New-GenAITaskRecord -Name 'recent' -Goal 'g' -WorkingDir 'C:\a' -Now '2026-06-15T00:00:00') -Root $root
            $bad = New-GenAITaskRecord -Name 'broken' -Goal 'g' -WorkingDir 'C:\b' -Now '2026-06-10T00:00:00'
            $bad.LastUsed = 'not-a-date'
            Save-GenAITask -Task $bad -Root $root
            $list = @(Get-GenAITaskList -Root $root)
            $list.Count | Should -Be 2
            $list[0].Name | Should -Be 'recent'
            $list[1].Name | Should -Be 'broken'
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITaskState' {
    It 'bumps LastUsed and updates only the passed fields without mutating the input' {
        InModuleScope PowerGenAI {
            $t = New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00'
            $out = Set-GenAITaskState -Task $t -Status 'active' -Now '2026-06-30T11:00:00'
            $out.LastUsed | Should -Be '2026-06-30T11:00:00'
            $out.Status   | Should -Be 'active'
            $out.Name     | Should -Be 'd'
            $out.Created  | Should -Be '2026-06-30T10:00:00'
            $t.Status     | Should -Be 'new'          # input not mutated
            $t.LastUsed   | Should -Be '2026-06-30T10:00:00'
        }
    }
    It 'keeps the existing Status/Steps when they are not passed' {
        InModuleScope PowerGenAI {
            $t = New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00'
            $t.Status = 'paused'
            $out = Set-GenAITaskState -Task $t -Now '2026-06-30T12:00:00'
            $out.Status | Should -Be 'paused'
            @($out.Steps).Count | Should -Be 0
        }
    }
    It 'keeps a single-step Steps array as an array (does not collapse) on the -Steps path' {
        InModuleScope PowerGenAI {
            $t = New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00'
            $out = Set-GenAITaskState -Task $t -Now '2026-06-30T11:00:00' -Steps @(@{ Index = 0; Description = 'only'; Status = 'pending' })
            $out.Steps -is [array] | Should -BeTrue
            @($out.Steps).Count | Should -Be 1
            $out.Steps[0].Description | Should -Be 'only'
        }
    }
    It 'keeps a single-step Steps array as an array (does not collapse) on the no--Steps path' {
        InModuleScope PowerGenAI {
            $t = New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00'
            $t.Steps = @(@{ Index = 0; Description = 'only'; Status = 'pending' })
            $out = Set-GenAITaskState -Task $t -Now '2026-06-30T11:00:00'
            $out.Steps -is [array] | Should -BeTrue
            @($out.Steps).Count | Should -Be 1
            $out.Steps[0].Description | Should -Be 'only'
        }
    }
}
Describe 'Add-GenAITaskAuditRecord' {
    It 'appends one JSON line to the task audit log' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'A'
            Add-GenAITaskAuditRecord -Name 'demo' -Record @{ event = 'created'; user = 'me' } -Root $root
            Add-GenAITaskAuditRecord -Name 'demo' -Record @{ event = 'paused'; user = 'me' } -Root $root
            $log = Join-Path (Join-Path $root 'demo') 'task-audit.jsonl'
            @(Get-Content -LiteralPath $log).Count | Should -Be 2
            (Get-Content -LiteralPath $log)[0] | Should -Match 'created'
        }
    }
    It 'never throws on an unwritable path' {
        InModuleScope PowerGenAI {
            { Add-GenAITaskAuditRecord -Name 'x' -Record @{ a = 1 } -Root "$([char]0)bad" } | Should -Not -Throw
        }
    }
}

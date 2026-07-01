BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Save/Import-GenAITask' {
    It 'round-trips a task including a populated Steps array' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'T'
            $rec = New-GenAITaskRecord -Name 'My Task' -Goal 'do things' -WorkingDir 'C:\w' -VerifyCommand 'v' -Model 'm' -Now '2026-06-30T10:00:00'
            $rec.Steps = @(
                @{ Index = 0; Description = 'first'; Status = 'done'; Result = 'ok' },
                @{ Index = 1; Description = 'second'; Status = 'pending'; Result = '' }
            )
            $rec.Status = 'active'
            Save-GenAITask -Task $rec -Root $root
            $back = Import-GenAITask -Name 'My Task' -Root $root
            $back.Name | Should -Be 'My Task'
            $back.Goal | Should -Be 'do things'
            $back.VerifyCommand | Should -Be 'v'
            $back.Status | Should -Be 'active'
            @($back.Steps).Count | Should -Be 2
            $back.Steps[0].Index | Should -Be 0
            $back.Steps[0].Description | Should -Be 'first'
            $back.Steps[0].Status | Should -Be 'done'
            $back.Steps[1].Status | Should -Be 'pending'
        }
    }
    It 'returns null for a missing task' {
        InModuleScope PowerGenAI {
            (Import-GenAITask -Name 'nope' -Root (Join-Path $TestDrive 'none')) | Should -BeNullOrEmpty
        }
    }
    It 'returns null (no throw) for a corrupt task.json' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'C'
            $dir = Join-Path $root 'bad'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'task.json') -Value '{ not json' -Encoding UTF8
            (Import-GenAITask -Name 'bad' -Root $root) | Should -BeNullOrEmpty
        }
    }
}

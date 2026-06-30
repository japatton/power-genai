BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITaskPath' {
    It 'points at PowerGenAI\Tasks' {
        InModuleScope PowerGenAI { (Get-GenAITaskPath) | Should -Match 'PowerGenAI[\\/]Tasks$' }
    }
}
Describe 'ConvertTo-GenAITaskSafeName' {
    It 'sanitizes unsafe characters to dashes and collapses runs' {
        InModuleScope PowerGenAI { (ConvertTo-GenAITaskSafeName -Name 'a/b: c') | Should -Be 'a-b-c' }
    }
    It 'returns task for an empty name' {
        InModuleScope PowerGenAI { (ConvertTo-GenAITaskSafeName -Name '   ') | Should -Be 'task' }
    }
}
Describe 'New-GenAITaskRecord' {
    It 'builds a new task with the documented defaults' {
        InModuleScope PowerGenAI {
            $r = New-GenAITaskRecord -Name 'demo' -Goal 'add a /foo command' -WorkingDir 'C:\work' -VerifyCommand './build.ps1 -Task Test' -Model 'm' -Now '2026-06-30T10:00:00'
            $r.Name | Should -Be 'demo'
            $r.Goal | Should -Be 'add a /foo command'
            $r.WorkingDir | Should -Be 'C:\work'
            $r.VerifyCommand | Should -Be './build.ps1 -Task Test'
            $r.Status | Should -Be 'new'
            $r.Model | Should -Be 'm'
            @($r.Steps).Count | Should -Be 0
            $r.Created | Should -Be '2026-06-30T10:00:00'
            $r.LastUsed | Should -Be '2026-06-30T10:00:00'
        }
    }
    It 'defaults VerifyCommand to empty' {
        InModuleScope PowerGenAI {
            (New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00').VerifyCommand | Should -Be ''
        }
    }
}

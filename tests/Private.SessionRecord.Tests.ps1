# tests/Private.SessionRecord.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'New-GenAISessionRecord' {
    It 'builds a fresh record' {
        InModuleScope PowerGenAI {
            $r = New-GenAISessionRecord -Name 'demo' -WorkingDir 'C:\work' -Model 'm' -Now '2026-06-18T00:00:00'
            $r.Name | Should -Be 'demo'; $r.WorkingDir | Should -Be 'C:\work'; $r.Model | Should -Be 'm'
            $r.Pinned | Should -BeFalse; $r.Created | Should -Be '2026-06-18T00:00:00'; $r.LastUsed | Should -Be '2026-06-18T00:00:00'
            @($r.Messages).Count | Should -Be 0
        }
    }
}
Describe 'Set-GenAISessionState' {
    It 'updates messages/model/role/provider and LastUsed without mutating the input' {
        InModuleScope PowerGenAI {
            $base = New-GenAISessionRecord -Name 'demo' -WorkingDir 'C:\work' -Model 'm' -Now '2026-06-18T00:00:00'
            $msgs = @(@{ role='user'; content='hi' }, @{ role='assistant'; content='yo' })
            $u = Set-GenAISessionState -Session $base -Messages $msgs -Model 'm2' -Role 'ps-engineer' -Provider 'ollama' -Now '2026-06-18T01:00:00'
            $u.Model | Should -Be 'm2'; $u.Role | Should -Be 'ps-engineer'; $u.Provider | Should -Be 'ollama'
            $u.LastUsed | Should -Be '2026-06-18T01:00:00'; @($u.Messages).Count | Should -Be 2
            @($base.Messages).Count | Should -Be 0   # input not mutated
            $base.Model | Should -Be 'm'
        }
    }
}

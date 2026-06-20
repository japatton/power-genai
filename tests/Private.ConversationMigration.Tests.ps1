# tests/Private.ConversationMigration.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'ConvertTo-GenAISessionRecordFromConversation' {
    It 'maps the wrapper shape (messages + role) to a session record' {
        InModuleScope PowerGenAI {
            $conv = '{"messages":[{"role":"user","content":"q"},{"role":"assistant","content":"a"}],"role":"ops-analyst"}' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 'acme' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-01T00:00:00'
            $rec.Name | Should -Be 'acme'
            $rec.WorkingDir | Should -Be 'C:\w'
            $rec.Model | Should -Be 'm'
            $rec.Role | Should -Be 'ops-analyst'
            $rec.Created | Should -Be '2026-06-01T00:00:00'
            $rec.LastUsed | Should -Be '2026-06-01T00:00:00'
            $rec.Pinned | Should -BeFalse
            @($rec.Messages).Count | Should -Be 2
            $rec.Messages[0].role | Should -Be 'user'
            $rec.Messages[1].content | Should -Be 'a'
        }
    }
    It 'maps a legacy bare array (no role) to a record with empty Role' {
        InModuleScope PowerGenAI {
            $conv = '[{"role":"user","content":"q"},{"role":"assistant","content":"a"}]' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 'old' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-02T00:00:00'
            $rec.Role | Should -Be ''
            @($rec.Messages).Count | Should -Be 2
        }
    }
    It 'skips malformed message entries' {
        InModuleScope PowerGenAI {
            $conv = '{"messages":[{"role":"user","content":"q"},{"role":"user"},{"content":"x"}],"role":null}' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 'n' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-03T00:00:00'
            @($rec.Messages).Count | Should -Be 1
            $rec.Role | Should -Be ''
        }
    }
    It 'tolerates a single-element bare array (PS unwraps it)' {
        InModuleScope PowerGenAI {
            $conv = '[{"role":"user","content":"only"}]' | ConvertFrom-Json
            $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $conv -Name 's' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-04T00:00:00'
            @($rec.Messages).Count | Should -Be 1
            $rec.Messages[0].content | Should -Be 'only'
        }
    }
}

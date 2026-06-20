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
Describe 'Invoke-GenAIConversationMigration' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:cvRoot = Join-Path $TestDrive ('conv-' + [Guid]::NewGuid().ToString('N'))
            $script:ssRoot = Join-Path $TestDrive ('sess-' + [Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $script:cvRoot -Force | Out-Null
            Mock Get-GenAISessionPath { $script:ssRoot }
        }
    }
    It 'imports each conversation as a session and renames the source folder' {
        InModuleScope PowerGenAI {
            '{"messages":[{"role":"user","content":"q"},{"role":"assistant","content":"a"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'acme.json') -Encoding UTF8
            '{"messages":[{"role":"user","content":"x"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'triage.json') -Encoding UTF8
            $n = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n | Should -Be 2
            $names = @(Get-GenAISessionList | ForEach-Object { $_.Name })
            $names | Should -Contain 'acme'
            $names | Should -Contain 'triage'
            Test-Path -LiteralPath $script:cvRoot | Should -BeFalse
            Test-Path -LiteralPath (Join-Path (Split-Path -Parent $script:cvRoot) 'conversations.migrated') | Should -BeTrue
        }
    }
    It 'suffixes a name that collides with an existing session' {
        InModuleScope PowerGenAI {
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'acme' -WorkingDir 'C:\x' -Model 'm' -Now '2026-06-01T00:00:00')
            '{"messages":[{"role":"user","content":"q"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'acme.json') -Encoding UTF8
            $n = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n | Should -Be 1
            @(Get-GenAISessionList | ForEach-Object { $_.Name }) | Should -Contain 'acme-2'
        }
    }
    It 'skips a corrupt file and still migrates the good ones' {
        InModuleScope PowerGenAI {
            'not valid json {' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'bad.json') -Encoding UTF8
            '{"messages":[{"role":"user","content":"q"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'good.json') -Encoding UTF8
            $n = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n | Should -Be 1
            @(Get-GenAISessionList | ForEach-Object { $_.Name }) | Should -Contain 'good'
        }
    }
    It 'returns 0 and does nothing when the dir is absent' {
        InModuleScope PowerGenAI {
            $n = Invoke-GenAIConversationMigration -Root (Join-Path $TestDrive 'nope') -WorkingDir 'C:\w'
            $n | Should -Be 0
        }
    }
    It 'is idempotent: a second run over the renamed dir migrates nothing' {
        InModuleScope PowerGenAI {
            '{"messages":[{"role":"user","content":"q"}],"role":null}' | Set-Content -LiteralPath (Join-Path $script:cvRoot 'acme.json') -Encoding UTF8
            Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w' | Out-Null
            $n2 = Invoke-GenAIConversationMigration -Root $script:cvRoot -WorkingDir 'C:\w'
            $n2 | Should -Be 0
        }
    }
}

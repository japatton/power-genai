# tests/Private.SessionStore.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Save/Import-GenAISession' {
    It 'round-trips a record through the registry' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'S'
            $rec = New-GenAISessionRecord -Name 'My Proj' -WorkingDir 'C:\work' -Model 'm' -Now '2026-06-18T00:00:00'
            $rec.Messages = @(@{ role='user'; content='hi' })
            Save-GenAISession -Session $rec -Root $root
            $loaded = Import-GenAISession -Name 'My Proj' -Root $root
            $loaded.Name | Should -Be 'My Proj'; $loaded.WorkingDir | Should -Be 'C:\work'
            @($loaded.Messages).Count | Should -Be 1
            $loaded.Messages[0].role | Should -Be 'user'; $loaded.Messages[0].content | Should -Be 'hi'
        }
    }
    It 'returns $null for a missing session' {
        InModuleScope PowerGenAI {
            Import-GenAISession -Name 'nope' -Root (Join-Path $TestDrive 'S') | Should -BeNullOrEmpty
        }
    }
    It 'returns $null for a corrupt record without throwing' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'S2'; $dir = Join-Path $root 'bad'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'session.json') -Value '{ not json'
            { Import-GenAISession -Name 'bad' -Root $root } | Should -Not -Throw
            Import-GenAISession -Name 'bad' -Root $root | Should -BeNullOrEmpty
        }
    }
}

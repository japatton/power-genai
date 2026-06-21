BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Loose object store' {
    It 'writes a blob to the canonical path and reads it back' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            New-Item -ItemType Directory -Path (Join-Path $TD '.git\objects') -Force | Out-Null
            $bytes = [System.Text.Encoding]::ASCII.GetBytes("hello`n")
            $id = Write-GenAIGitObject -RepoPath $TD -Type 'blob' -Content $bytes
            $id | Should -Be 'ce013625030ba8dba906f756967f9e9ca394464a'
            (Test-Path (Join-Path $TD '.git\objects\ce\013625030ba8dba906f756967f9e9ca394464a')) | Should -BeTrue
            $o = Read-GenAIGitLooseObject -RepoPath $TD -Id $id
            $o.Type | Should -Be 'blob'
            [System.Text.Encoding]::ASCII.GetString($o.Content) | Should -Be "hello`n"
        }
    }
    It 'is idempotent (second write does not throw and keeps the object)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            New-Item -ItemType Directory -Path (Join-Path $TD '.git\objects') -Force | Out-Null
            $b = [System.Text.Encoding]::ASCII.GetBytes('abc')
            $id1 = Write-GenAIGitObject -RepoPath $TD -Type 'blob' -Content $b
            $id2 = Write-GenAIGitObject -RepoPath $TD -Type 'blob' -Content $b
            $id1 | Should -Be $id2
            (Read-GenAIGitLooseObject -RepoPath $TD -Id $id1).Content.Length | Should -Be 3
        }
    }
    It 'returns $null for an absent loose object' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            New-Item -ItemType Directory -Path (Join-Path $TD '.git\objects') -Force | Out-Null
            Read-GenAIGitLooseObject -RepoPath $TD -Id ('0' * 40) | Should -BeNullOrEmpty
        }
    }
}

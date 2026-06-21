BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Object resolver' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:Root '.git\objects') -Force | Out-Null
    }
    It 'returns a full id as-is (lowercased)' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            $id = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes('x'))
            Resolve-GenAIGitId -RepoPath $Root -Id $id.ToUpperInvariant() | Should -Be $id
        }
    }
    It 'resolves a unique abbreviated id' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            $id = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes('hello'))
            Resolve-GenAIGitId -RepoPath $Root -Id $id.Substring(0, 8) | Should -Be $id
        }
    }
    It 'returns $null for an unknown prefix' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            Resolve-GenAIGitId -RepoPath $Root -Id 'deadbe' | Should -BeNullOrEmpty
        }
    }
    It 'fetches object content by id' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            $id = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes("hello`n"))
            $o = Get-GenAIGitObject -RepoPath $Root -Id $id
            $o.Type | Should -Be 'blob'
            [System.Text.Encoding]::ASCII.GetString($o.Content) | Should -Be "hello`n"
        }
    }
    It 'throws when the object cannot be found' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            { Get-GenAIGitObject -RepoPath $Root -Id ('0' * 40) } | Should -Throw '*not found*'
        }
    }
}

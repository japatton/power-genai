BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'New-GenAIMemory (/remember)' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }
    It 'registers the remember slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('remember') | Should -BeTrue
            $script:GenAISlashCommands['remember'].Type | Should -Be 'Action'
        }
    }
    It 'writes a project fact to the workspace scope by default' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'The suite needs Pester 5 not 6' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Scope  | Should -Be 'workspace'
            $l[0].Type   | Should -Be 'project'
            $l[0].Source | Should -Be 'human'
            $l[0].Body   | Should -Be 'The suite needs Pester 5 not 6'
        }
    }
    It 'sends a user-type fact to the global scope (type-driven default)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--type user I prefer pros and cons lists' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l[0].Scope | Should -Be 'global'
            $l[0].Type  | Should -Be 'user'
            $l[0].Body  | Should -Be 'I prefer pros and cons lists'
        }
    }
    It 'honours an explicit --global override on a project fact' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--global Forgejo is the canonical git host' -Root $R
            (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0].Scope | Should -Be 'global'
        }
    }
    It 'derives a safe lowercased name and a description' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'Pester 5 is required. Six breaks discovery.' -Root $R
            $m = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0]
            $m.Name        | Should -Match '^[a-z0-9-]+$'
            $m.Description | Should -Be 'Pester 5 is required.'
        }
    }
    It 'refuses empty input without writing anything' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '   ' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'refreshes the cache so the new fact is in the standing prompt immediately' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'Cache invalidation works' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'Cache invalidation works|cache-invalidation-works'
        }
    }
    It 'refuses a fact with no alphanumeric content in its opening words, so it cannot degenerate to session.md' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '!!!' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'accepts a legitimate fact that begins with the word session' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'session timeouts must be 30 minutes for the gateway' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Body | Should -Be 'session timeouts must be 30 minutes for the gateway'
        }
    }
}

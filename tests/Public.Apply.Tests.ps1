BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIApply (/apply)' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:work = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $script:work -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $script:work
            $script:genAISessionWorkingDir = $script:work
            $script:genAIActiveSession = @{ Name = 'sess' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' })
            # keep all side effects off the gateway / module Logs / real checkpoints
            Mock Get-GenAIApplyCritique { '' }
            Mock New-GenAICheckpoint { @{ Id = 7 } }
            Mock Add-GenAIApplyAuditRecord { }
            Mock Write-GenAIOutput { }
        }
    }
    It 'is registered as /apply' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('apply') | Should -BeTrue }
    }
    It 'applies the change-set on confirm, checkpoints first, and audits' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"out.txt","content":"GENERATED"}]}' }
            Mock Read-GenAIPrompt { 'n' } -ParameterFilter { $Prompt -match 'Commit' }
            Mock Read-GenAIPrompt { 'y' } -ParameterFilter { $Prompt -match 'Apply' }
            Invoke-GenAIApply -CommandInput 'make out.txt'
            [System.IO.File]::ReadAllText((Join-Path $script:work 'out.txt')) | Should -Be 'GENERATED'
            Should -Invoke New-GenAICheckpoint -Times 1 -Exactly
            Should -Invoke Add-GenAIApplyAuditRecord -ParameterFilter { $Record.decision -eq 'applied' }
        }
    }
    It 'writes nothing when the user declines' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"out.txt","content":"X"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIApply -CommandInput 'make out.txt'
            (Test-Path -LiteralPath (Join-Path $script:work 'out.txt')) | Should -BeFalse
            Should -Invoke New-GenAICheckpoint -Times 0 -Exactly
        }
    }
    It 'aborts (no write) when a .ps1 change has a syntax error' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"bad.ps1","content":"function {"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIApply -CommandInput 'add bad.ps1'
            (Test-Path -LiteralPath (Join-Path $script:work 'bad.ps1')) | Should -BeFalse
            Should -Invoke New-GenAICheckpoint -Times 0 -Exactly
        }
    }
    It 'audits decision=error (no write) when the response is malformed JSON' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'not valid json' }
            Invoke-GenAIApply -CommandInput 'do x'
            Should -Invoke Add-GenAIApplyAuditRecord -ParameterFilter { $Record.decision -eq 'error' }
            Should -Invoke New-GenAICheckpoint -Times 0 -Exactly
        }
    }
    It 'commits when the user accepts the commit offer' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"c.txt","content":"data"}]}' }
            Mock Read-GenAIPrompt { 'y' } -ParameterFilter { $Prompt -match 'Apply' }
            Mock Read-GenAIPrompt { 'y' } -ParameterFilter { $Prompt -match 'Commit' }
            Invoke-GenAIApply -CommandInput 'add c.txt'
            @(Get-GenAIGitLog -RepoPath $script:work).Count | Should -Be 1
        }
    }
}

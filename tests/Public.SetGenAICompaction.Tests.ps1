BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAICompaction (/compact)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            $script:genAIClaudeSessionId = 'leftover'
            $script:genAITuiActive = $false
            $script:genAIActiveModel = 'm'
        }
    }
    It 'is registered as /compact' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('compact') | Should -BeTrue }
    }
    It 'does nothing for a short history' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(@{ role='user'; content='a' }, @{ role='assistant'; content='b' })
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { 'SUMMARY' }
            Set-GenAICompaction -CommandInput ''
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
            $script:genAIChatHistory.Count | Should -Be 2
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Nothing to compact' }
        }
    }
    It 'summarizes the old turns, keeps recent ones, and resets the claude session' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role='user'; content='q1' }, @{ role='assistant'; content='a1' },
                @{ role='user'; content='q2' }, @{ role='assistant'; content='a2' },
                @{ role='user'; content='q3' }, @{ role='assistant'; content='a3' },
                @{ role='user'; content='q4' }, @{ role='assistant'; content='a4' }
            )
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { 'COMPACT SUMMARY' }
            Set-GenAICompaction -CommandInput ''
            Should -Invoke Invoke-GenAIBuildCall -Times 1 -Exactly
            $script:genAIChatHistory.Count | Should -Be 5      # summary + last 4
            $script:genAIChatHistory[0].role | Should -Be 'system'
            $script:genAIChatHistory[0].content | Should -Match 'COMPACT SUMMARY'
            $script:genAIChatHistory[1].content | Should -Be 'q3'
            $null -eq $script:genAIClaudeSessionId | Should -BeTrue
        }
    }
    It 'passes the focus hint through to the summarizer' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role='user'; content='q1' }, @{ role='assistant'; content='a1' },
                @{ role='user'; content='q2' }, @{ role='assistant'; content='a2' },
                @{ role='user'; content='q3' }, @{ role='assistant'; content='a3' }
            )
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall {
                if (($Messages[0].content -notmatch 'firewall')) { throw 'NO FOCUS' }
                'S'
            }
            Set-GenAICompaction -CommandInput 'firewall'
            Should -Invoke Invoke-GenAIBuildCall -Times 1 -Exactly
        }
    }
    It 'leaves history intact when the summarize call fails' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role='user'; content='q1' }, @{ role='assistant'; content='a1' },
                @{ role='user'; content='q2' }, @{ role='assistant'; content='a2' },
                @{ role='user'; content='q3' }, @{ role='assistant'; content='a3' }
            )
            $before = $script:genAIChatHistory.Count
            Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { throw 'gateway down' }
            Set-GenAICompaction -CommandInput ''
            $script:genAIChatHistory.Count | Should -Be $before
            $script:genAIClaudeSessionId | Should -Be 'leftover'   # a failed compact must NOT drop the claude session
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Compaction failed' }
        }
    }
}

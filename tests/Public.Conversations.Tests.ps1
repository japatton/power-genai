BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Conversation save/load' {
    It 'round-trips the conversation history through save and load' {
        $dir = Join-Path $TestDrive 'conv1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'rt'
            $script:genAIChatHistory = @()
            Import-GenAIConversation -CommandInput 'rt'
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIChatHistory[0].role | Should -Be 'user'
            $script:genAIChatHistory[1].content | Should -Be 'yo'
        }
    }

    It 'saves nothing when the conversation is empty' {
        $dir = Join-Path $TestDrive 'conv2'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @()
            Save-GenAIConversation -CommandInput 'empty'
            (Test-Path (Join-Path $d 'empty.json')) | Should -BeFalse
        }
    }

    It 'reports a missing conversation on load without throwing' {
        $dir = Join-Path $TestDrive 'conv3'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            { Import-GenAIConversation -CommandInput 'does-not-exist' } | Should -Not -Throw
        }
    }

    It 'registers /save, /load, and /conversations' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('save') | Should -BeTrue
            $script:GenAISlashCommands.ContainsKey('load') | Should -BeTrue
            $script:GenAISlashCommands.ContainsKey('conversations') | Should -BeTrue
        }
    }
}

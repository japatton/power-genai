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

    It 'auto-names a no-name save from the fast model' {
        $dir = Join-Path $TestDrive 'auto1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            Mock Invoke-GenAIBuildCall { 'Firewall RDP Investigation' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'rdp blocked' }, @{ role = 'assistant'; content = 'rule X' })
            Save-GenAIConversation -CommandInput ''
            (Test-Path (Join-Path $d 'firewall-rdp-investigation.json')) | Should -BeTrue
            $script:genAICurrentConversation | Should -Be 'firewall-rdp-investigation'
        }
    }

    It 'falls back to a timestamp when the title call fails' {
        $dir = Join-Path $TestDrive 'auto2'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            Mock Invoke-GenAIBuildCall { throw 'no gateway' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' })
            Save-GenAIConversation -CommandInput ''
            @(Get-ChildItem -LiteralPath $d -Filter 'session-*.json').Count | Should -Be 1
        }
    }

    It 'disambiguates an auto-name collision instead of clobbering' {
        $dir = Join-Path $TestDrive 'auto3'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            Mock Invoke-GenAIBuildCall { 'Login Anomaly' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' })
            Save-GenAIConversation -CommandInput ''
            Save-GenAIConversation -CommandInput ''
            (Test-Path (Join-Path $d 'login-anomaly.json'))   | Should -BeTrue
            (Test-Path (Join-Path $d 'login-anomaly-2.json')) | Should -BeTrue
        }
    }

    It 'records the current conversation name on load' {
        $dir = Join-Path $TestDrive 'cur1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'mychat'
            $script:genAICurrentConversation = 'something-else'
            Import-GenAIConversation -CommandInput 'mychat'
            $script:genAICurrentConversation | Should -Be 'mychat'
        }
    }
}

Describe 'Conversation rename' {
    It 'renames the current conversation file' {
        $dir = Join-Path $TestDrive 'ren1'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'oldname'
            Rename-GenAIConversation -CommandInput 'newname'
            (Test-Path (Join-Path $d 'oldname.json')) | Should -BeFalse
            (Test-Path (Join-Path $d 'newname.json')) | Should -BeTrue
            $script:genAICurrentConversation | Should -Be 'newname'
        }
    }
    It 'reports when there is nothing to rename' {
        InModuleScope PowerGenAI {
            $script:genAICurrentConversation = $null
            { Rename-GenAIConversation -CommandInput 'x' } | Should -Not -Throw
        }
    }
    It 'refuses to clobber an existing conversation' {
        $dir = Join-Path $TestDrive 'ren2'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Mock Get-GenAIConversationPath { $d }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            Save-GenAIConversation -CommandInput 'taken'
            Save-GenAIConversation -CommandInput 'current'   # current = 'current'
            Rename-GenAIConversation -CommandInput 'taken'
            (Test-Path (Join-Path $d 'current.json')) | Should -BeTrue   # unchanged
            (Test-Path (Join-Path $d 'taken.json'))   | Should -BeTrue
            $script:genAICurrentConversation | Should -Be 'current'
        }
    }
    It 'registers /rename' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('rename') | Should -BeTrue
        }
    }
}

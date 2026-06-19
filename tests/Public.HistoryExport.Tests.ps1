BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAIMarkdownTranscript' {
    It 'renders frontmatter and role sections in order' {
        InModuleScope PowerGenAI {
            $msgs = @(
                @{ role = 'user'; content = 'first question' },
                @{ role = 'assistant'; content = 'first answer' },
                @{ role = 'system'; content = 'context note' }
            )
            $md = ConvertTo-GenAIMarkdownTranscript -Messages $msgs -Model 'm1' -Provider 'stark'
            $md | Should -Match '(?s)^---.*model: m1.*provider: stark.*turns: 3.*---'
            $md | Should -Match '(?s)## User.*first question.*## Assistant.*first answer.*## System.*context note'
        }
    }
    It 'handles an empty history' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAIMarkdownTranscript -Messages @() -Model 'm' -Provider 'p') | Should -Match 'turns: 0'
        }
    }
}

Describe 'Export-GenAIConversation (/export)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIChatHistory = @() } }
    It 'is registered as /export' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('export') | Should -BeTrue }
    }
    It 'refuses an empty history' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Export-GenAIConversation -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Nothing to export' }
        }
    }
    It 'writes markdown to an explicit path' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'q' }, @{ role = 'assistant'; content = 'a' })
            $script:genAIActiveModel = 'm1'
            Mock Write-Host { }
            $out = Join-Path $TD 'x.md'
            Export-GenAIConversation -CommandInput $out
            (Get-Content -Path $out -Raw) | Should -Match '## User'
        }
    }
    It 'reports failure for an unwritable explicit path instead of false success' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'q' }, @{ role = 'assistant'; content = 'a' })
            Mock Write-Host { }
            Export-GenAIConversation -CommandInput 'C:\definitely\missing\dir\x.md' 2>$null
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Export failed' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -match 'Exported \d+ turns' }
        }
    }
    It 'clip copies to the clipboard' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'q' }, @{ role = 'assistant'; content = 'a' })
            Mock Set-Clipboard { }
            Mock Write-Host { }
            Export-GenAIConversation -CommandInput 'clip'
            Should -Invoke Set-Clipboard -Times 1 -Exactly
        }
    }
}

Describe 'Search-GenAIConversation (/history)' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:histDir = Join-Path $TD 'conv'
            New-Item -ItemType Directory -Path $script:histDir -Force | Out-Null
            @{ messages = @(@{ role = 'user'; content = 'firewall rule for rdp' }, @{ role = 'assistant'; content = 'use 3389' }) } |
                ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $script:histDir 'net-chat.json')
            @{ messages = @(@{ role = 'user'; content = 'pester mocking' }, @{ role = 'assistant'; content = 'InModuleScope' }) } |
                ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $script:histDir 'test-chat.json')
        }
    }
    It 'is registered as /history' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('history') | Should -BeTrue }
    }
    It 'bare lists all saves with snippets' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIConversationPath { $script:histDir }
            Mock Write-Host { }
            Search-GenAIConversation -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'net-chat' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'test-chat' }
        }
    }
    It 'a query filters to content matches with counts' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIConversationPath { $script:histDir }
            Mock Write-Host { }
            Search-GenAIConversation -CommandInput 'firewall'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'net-chat' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -match 'test-chat' }
        }
    }
}

Describe 'Export-GenAIConversation defaults to the session dir' {
    It 'writes the transcript into the session working dir when no path is given' {
        InModuleScope PowerGenAI {
            $dir = (Get-Item $TestDrive).FullName
            $script:genAISessionWorkingDir = $dir
            $script:genAIChatHistory = @(@{ role='user'; content='hi' }, @{ role='assistant'; content='yo' })
            Mock Write-Host { }
            Export-GenAIConversation -CommandInput ''
            @(Get-ChildItem -LiteralPath $dir -Filter 'chat-*.md').Count | Should -BeGreaterThan 0
        }
    }
}

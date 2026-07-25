BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Module import and exports' {
    It 'exports the expected public functions' {
        $names = (Get-Command -Module PowerGenAI).Name
        $names | Should -Contain 'Start-GenAIChat'
        $names | Should -Contain 'New-GenAIFeature'
        $names | Should -Contain 'Get-GenAIModels'
        $names | Should -Contain 'Invoke-GenAIHotReload'
    }
}

Describe 'Slash command registration' {
    It 'registers the expected slash commands on import' {
        InModuleScope PowerGenAI {
            $keys = @($script:GenAISlashCommands.Keys)
            $keys | Should -Contain 'models'
            $keys | Should -Contain 'buildfeature'
            $keys | Should -Contain 'clear'
            $keys | Should -Contain 'run'
            $keys | Should -Contain 'review'
        }
    }
}

Describe '/reload re-registers commands' {
    BeforeEach {
        InModuleScope PowerGenAI {
            # /reload now re-reads the memory store; keep it off the REAL per-user store.
            $script:mroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAIAppDataRoot { $script:mroot }
        }
    }
    It 'repopulates the registry after a clear + reload' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.Clear()
            $script:GenAISlashCommands.Count | Should -Be 0
            Invoke-GenAIHotReload
            @($script:GenAISlashCommands.Keys) | Should -Contain 'models'
            @($script:GenAISlashCommands.Keys) | Should -Contain 'buildfeature'
        }
    }
    It 'invalidates the memory cache so a hand-edited memory reaches the standing prompt' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAISessionWorkingDir = Join-Path $script:mroot 'ws'
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
            Import-GenAIMemoryStore
            (Get-GenAISystemPrompt) | Should -Not -Match 'hand-edited-fact'
            # Simulate the user editing the store by hand while the session is live.
            Save-GenAIMemory -Scope global -Memory @{
                Name = 'hand-edited-fact'; Description = 'added by a hand edit'; Type = 'user'
                Triggers = @(); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'b'
            } | Out-Null
            (Get-GenAISystemPrompt) | Should -Not -Match 'hand-edited-fact'
            Invoke-GenAIHotReload
            # Assert on what Get-GenAISystemPrompt actually reads, not merely on the cache variable:
            # /reload dot-sources into other scopes, so module-scope visibility is the real contract.
            (Get-GenAISystemPrompt) | Should -Match 'hand-edited-fact'
        }
    }
}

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
    It 'repopulates the registry after a clear + reload' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.Clear()
            $script:GenAISlashCommands.Count | Should -Be 0
            Invoke-GenAIHotReload
            @($script:GenAISlashCommands.Keys) | Should -Contain 'models'
            @($script:GenAISlashCommands.Keys) | Should -Contain 'buildfeature'
        }
    }
}

Describe 'Conversation commands deprecated' {
    It 'flags the six conversation commands as deprecated in the registry' {
        InModuleScope PowerGenAI {
            foreach ($n in 'save','load','conversations','resume','history','rename') {
                $script:GenAISlashCommands[$n].Deprecated | Should -BeTrue -Because "$n should be deprecated"
            }
        }
    }
    It 'keeps session and core commands non-deprecated' {
        InModuleScope PowerGenAI {
            [bool]$script:GenAISlashCommands['session'].Deprecated | Should -BeFalse
        }
    }
}

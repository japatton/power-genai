BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Import-PowerGenAIForTest hands every test file a fresh module state' {
    # The helper imports the module once per run and restores a snapshot of its script-scope
    # variables for every later file. These prove the restore, because if it silently did nothing
    # the suite would still pass today and start failing, order-dependently, some other day.
    AfterEach { $env:POWERGENAI_TEST_FRESH_IMPORT = $null }

    It 'reuses the loaded module rather than importing it again' {
        $before = Get-Module PowerGenAI
        Import-PowerGenAIForTest
        [object]::ReferenceEquals((Get-Module PowerGenAI), $before) | Should -BeTrue
    }
    It 'puts a reassigned variable back' {
        InModuleScope PowerGenAI { $script:genAIChatHistory = @(@{ role = 'user'; content = 'leaked' }); $script:genAIActiveModel = 'leaked-model' }
        Import-PowerGenAIForTest
        InModuleScope PowerGenAI {
            $null -eq $script:genAIChatHistory | Should -BeTrue -Because 'a fresh import leaves it unset'
            $script:genAIActiveModel | Should -Not -Be 'leaked-model'
        }
    }
    It 'removes a variable the previous file created' {
        InModuleScope PowerGenAI { $script:genAITestOnlyLeak = 'x' }
        Import-PowerGenAIForTest
        InModuleScope PowerGenAI { $null -eq $script:genAITestOnlyLeak | Should -BeTrue }
        @(& (Get-Module PowerGenAI) { Get-Variable -Scope Script -Name genAITestOnlyLeak -ErrorAction SilentlyContinue }).Count | Should -Be 0
    }
    It 'undoes a key added to, and a key removed from, a module collection' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands['leaked-command'] = @{ Description = 'x' }
            $script:GenAISlashCommands.Remove('clear')
        }
        Import-PowerGenAIForTest
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('leaked-command') | Should -BeFalse
            $script:GenAISlashCommands.ContainsKey('clear') | Should -BeTrue
        }
    }
    It 'restores from the snapshot repeatedly (a restore must not hand out the snapshot itself)' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands['leak-one'] = @{} }
        Import-PowerGenAIForTest
        InModuleScope PowerGenAI { $script:GenAISlashCommands['leak-two'] = @{} }
        Import-PowerGenAIForTest
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('leak-one') | Should -BeFalse
            $script:GenAISlashCommands.ContainsKey('leak-two') | Should -BeFalse
        }
    }
    It 'leaves the memory cache empty, as a fresh import through this helper always has' {
        InModuleScope PowerGenAI { $script:GenAIMemory = @(@{ Name = 'leak' }); $script:GenAIMemoryIndex = 'KNOWN FACTS leak' }
        Import-PowerGenAIForTest
        InModuleScope PowerGenAI {
            @($script:GenAIMemory).Count | Should -Be 0
            $script:GenAIMemoryIndex | Should -Be ''
        }
    }
    It 'the snapshot covers the state the module actually keeps' {
        $names = @($global:PowerGenAITestSnapshot.Values.Keys)
        $names | Should -Contain 'GenAISlashCommands'
        $names | Should -Contain 'GenAISkills'
        $names | Should -Contain 'GenAIMemoryIndex'
        $names.Count | Should -BeGreaterThan 10
    }
    It 'imports afresh when the loaded module is not the one that was snapshotted' {
        $before = Get-Module PowerGenAI
        Import-Module (Join-Path $PSScriptRoot '..\PowerGenAI.psd1') -Force -Global      # what a test doing its own import leaves behind
        $foreign = Get-Module PowerGenAI
        [object]::ReferenceEquals($foreign, $before) | Should -BeFalse
        Import-PowerGenAIForTest
        $after = Get-Module PowerGenAI
        [object]::ReferenceEquals($after, $foreign) | Should -BeFalse -Because 'a module somebody else imported is not a known state'
        [object]::ReferenceEquals($after, $global:PowerGenAITestSnapshot.Module) | Should -BeTrue
    }
    It 'POWERGENAI_TEST_FRESH_IMPORT forces the old import-every-time behaviour' {
        $before = Get-Module PowerGenAI
        $env:POWERGENAI_TEST_FRESH_IMPORT = '1'
        Import-PowerGenAIForTest
        [object]::ReferenceEquals((Get-Module PowerGenAI), $before) | Should -BeFalse
    }
}

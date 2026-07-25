BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Import-GenAIMemoryStore' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }
    It 'populates an empty array and an empty index for an empty store' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            $null -eq $script:GenAIMemory | Should -BeFalse
            @($script:GenAIMemory).Count | Should -Be 0
            $script:GenAIMemoryIndex | Should -Be ''
        }
    }
    It 'caches the records and the rendered index' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'cached'; Description = 'desc'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'b' } | Out-Null
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            @($script:GenAIMemory).Count | Should -Be 1
            $script:GenAIMemory[0].Name  | Should -Be 'cached'
            $script:GenAIMemoryIndex     | Should -Match 'cached'
        }
    }
    It 'reflects a new memory only after being re-run (explicit invalidation)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'later'; Description = 'd'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'b' } | Out-Null
            @($script:GenAIMemory).Count | Should -Be 0
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            @($script:GenAIMemory).Count | Should -Be 1
        }
    }
    It 'returns the records with -PassThru' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'pt'; Description = 'd'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'b' } | Out-Null
            @(Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w' -PassThru).Count | Should -Be 1
        }
    }
}

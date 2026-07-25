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
    It 'loads the cwd workspace when WorkingDir is omitted (the module-load path)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # Import-GenAIMemoryStore runs at module load with no -WorkingDir and no session working
            # dir set, so it resolves the workspace scope from the current location. TestHelpers
            # resets the cache after import for hermeticity (keep it), which leaves this path
            # otherwise untested - and it is the path the stale-index bug lived in.
            $here = Join-Path $R 'launch-cwd'
            New-Item -ItemType Directory -Path $here -Force | Out-Null
            Push-Location -LiteralPath $here
            try {
                Save-GenAIMemory -Root $R -Scope workspace -WorkingDir (Get-Location).Path -Memory @{
                    Name = 'cwd-fact'; Description = 'lives in the launch cwd'; Type = 'project'
                    Source = 'human'; Triggers = @(); Created = 'c'; Updated = 'u'; Body = 'b'
                } | Out-Null
                $script:genAISessionWorkingDir = $null
                Import-GenAIMemoryStore -Root $R
                @($script:GenAIMemory).Count | Should -Be 1
                $script:GenAIMemory[0].Name  | Should -Be 'cwd-fact'
                $script:GenAIMemoryIndex     | Should -Match 'cwd-fact'
            } finally { Pop-Location }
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

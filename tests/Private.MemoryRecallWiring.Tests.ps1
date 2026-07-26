BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAIRecallBlock' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'pester-pin'; Type = 'project'; Description = 'suite needs five'; Triggers = @('pester'); Body = 'pin to Pester 5'; Source = 'human' }
            )
            $script:GenAIRecalledBlock = ''
            $script:GenAIRecalledNames = @()
            $script:genAIRecallForced = @()
        }
    }
    It 'sets the block and the names when a fact matches' {
        InModuleScope PowerGenAI {
            Update-GenAIRecallBlock -UserText 'why does pester fail' -AssistantText ''
            $script:GenAIRecalledBlock | Should -Match 'pin to Pester 5'
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
        }
    }
    It 'clears the block when nothing matches' {
        InModuleScope PowerGenAI {
            Update-GenAIRecallBlock -UserText 'kubernetes helm' -AssistantText ''
            $script:GenAIRecalledBlock | Should -Be ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
    It 'consumes a forced recall once and then clears it' {
        InModuleScope PowerGenAI {
            $script:genAIRecallForced = @('pester-pin')
            Update-GenAIRecallBlock -UserText 'nothing relevant' -AssistantText ''
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
            @($script:genAIRecallForced).Count | Should -Be 0
            Update-GenAIRecallBlock -UserText 'nothing relevant' -AssistantText ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
    It 'does not throw when the memory cache is empty' {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @()
            { Update-GenAIRecallBlock -UserText 'anything' } | Should -Not -Throw
            $script:GenAIRecalledBlock | Should -Be ''
        }
    }
}

Describe 'Get-GenAISystemPrompt with recall' {
    It 'places the recalled block after the index and before the role' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'PROJECTCTX'
            $script:GenAIMemoryIndex = 'MEMIDX'
            $script:GenAIRecalledBlock = 'RECALLBLOCK'
            $script:genAIActiveRole = @{ Name = 'r'; System = 'ROLESYS' }
            $s = Get-GenAISystemPrompt
            $s.IndexOf('PROJECTCTX') | Should -BeLessThan $s.IndexOf('MEMIDX')
            $s.IndexOf('MEMIDX')     | Should -BeLessThan $s.IndexOf('RECALLBLOCK')
            $s.IndexOf('RECALLBLOCK')| Should -BeLessThan $s.IndexOf('ROLESYS')
        }
    }
    It 'omits the recall part when the block is empty' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'ONLYCTX'
            $script:GenAIMemoryIndex = ''
            $script:GenAIRecalledBlock = ''
            $script:genAIActiveRole = $null
            Get-GenAISystemPrompt | Should -Be 'ONLYCTX'
        }
    }
    It 'tolerates the recall variable being unset' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'CTX'
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            Remove-Variable -Name GenAIRecalledBlock -Scope Script -ErrorAction SilentlyContinue
            { Get-GenAISystemPrompt } | Should -Not -Throw
            Get-GenAISystemPrompt | Should -Be 'CTX'
        }
    }
}

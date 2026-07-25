BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAISystemPrompt with memory' {
    It 'includes the cached memory index' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = ''
            $script:genAIActiveRole = $null
            $script:GenAIMemoryIndex = 'KNOWN FACTS: - x (user): y'
            Get-GenAISystemPrompt | Should -Match 'KNOWN FACTS'
        }
    }
    It 'orders parts project-context, memory, role' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'PROJECTCTX'
            $script:GenAIMemoryIndex = 'MEMIDX'
            $script:genAIActiveRole = @{ Name = 'r'; System = 'ROLESYS' }
            $s = Get-GenAISystemPrompt
            $s.IndexOf('PROJECTCTX') | Should -BeLessThan $s.IndexOf('MEMIDX')
            $s.IndexOf('MEMIDX')     | Should -BeLessThan $s.IndexOf('ROLESYS')
        }
    }
    It 'omits memory when the index is empty' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'ONLYCTX'
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            Get-GenAISystemPrompt | Should -Be 'ONLYCTX'
        }
    }
    It 'returns an empty string when nothing is set' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = ''
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            Get-GenAISystemPrompt | Should -Be ''
        }
    }
    It 'tolerates an unset memory index variable' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'CTX'
            Remove-Variable -Name GenAIMemoryIndex -Scope Script -ErrorAction SilentlyContinue
            $script:genAIActiveRole = $null
            { Get-GenAISystemPrompt } | Should -Not -Throw
            Get-GenAISystemPrompt | Should -Be 'CTX'
        }
    }
}

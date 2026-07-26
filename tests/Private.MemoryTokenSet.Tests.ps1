BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryTokenSet' {
    It 'lowercases and splits on non-word characters' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'Pester-5 FAILS, badly!')
            $t | Should -Contain 'pester'
            $t | Should -Contain '5'
            $t | Should -Contain 'fails'
            $t | Should -Contain 'badly'
        }
    }
    It 'drops common English stopwords' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'the build is not a problem for me')
            $t | Should -Contain 'build'
            $t | Should -Contain 'problem'
            $t | Should -Not -Contain 'the'
            $t | Should -Not -Contain 'is'
            $t | Should -Not -Contain 'not'
            $t | Should -Not -Contain 'a'
            $t | Should -Not -Contain 'for'
        }
    }
    It 'dedupes repeated words' {
        InModuleScope PowerGenAI {
            @(Get-GenAIMemoryTokenSet -Text 'pester pester PESTER').Count | Should -Be 1
        }
    }
    It 'keeps Unicode letters and digits' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'café проект 42')
            $t | Should -Contain 'café'
            $t | Should -Contain 'проект'
            $t | Should -Contain '42'
        }
    }
    It 'returns an empty array for empty or stopword-only text' {
        InModuleScope PowerGenAI {
            @(Get-GenAIMemoryTokenSet -Text '').Count | Should -Be 0
            @(Get-GenAIMemoryTokenSet -Text '   ').Count | Should -Be 0
            @(Get-GenAIMemoryTokenSet -Text 'the a is of').Count | Should -Be 0
        }
    }
    It 'does not throw on punctuation-only input' {
        InModuleScope PowerGenAI {
            { Get-GenAIMemoryTokenSet -Text '!!! ??? ---' } | Should -Not -Throw
            @(Get-GenAIMemoryTokenSet -Text '!!! ??? ---').Count | Should -Be 0
        }
    }
    It 'drops single-character tokens except digits' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'x 5 ab')
            $t | Should -Not -Contain 'x'
            $t | Should -Contain '5'
            $t | Should -Contain 'ab'
        }
    }
}

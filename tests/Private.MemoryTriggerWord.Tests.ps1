BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryTriggerWord' {
    It 'derives content words from the fact text' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTriggerWord -Text 'The test suite needs Pester 5, not 6')
            $t | Should -Contain 'test'
            $t | Should -Contain 'suite'
            $t | Should -Contain 'pester'
            $t | Should -Not -Contain 'the'
        }
    }
    It 'caps the list at Max and preserves text order' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTriggerWord -Text 'alpha bravo charlie delta echo' -Max 3)
            $t.Count | Should -Be 3
            $t[0] | Should -Be 'alpha'
            $t[1] | Should -Be 'bravo'
            $t[2] | Should -Be 'charlie'
        }
    }
    It 'defaults to at most 8 triggers' {
        InModuleScope PowerGenAI {
            $words = (1..20 | ForEach-Object { "word$_" }) -join ' '
            @(Get-GenAIMemoryTriggerWord -Text $words).Count | Should -Be 8
        }
    }
    It 'returns an empty array for text with no content words' {
        InModuleScope PowerGenAI {
            @(Get-GenAIMemoryTriggerWord -Text 'the a of is').Count | Should -Be 0
            @(Get-GenAIMemoryTriggerWord -Text '').Count | Should -Be 0
        }
    }
    It 'produces triggers the shared tokenizer can match (the contract that makes recall work)' {
        InModuleScope PowerGenAI {
            $fact = 'The build must always pass before merging'
            $derived = @(Get-GenAIMemoryTriggerWord -Text $fact)
            $turn = @(Get-GenAIMemoryTokenSet -Text 'why did the build fail before merging?')
            # At least one derived trigger must appear in a turn that talks about the same thing.
            @($derived | Where-Object { $turn -contains $_ }).Count | Should -BeGreaterThan 0
        }
    }
}

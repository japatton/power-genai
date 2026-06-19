BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Test-GenAITableRow' {
    It 'recognizes a pipe row' {
        InModuleScope PowerGenAI { Test-GenAITableRow -Line '| a | b |' | Should -Be 'Pipe' }
    }
    It 'recognizes a delimiter row (with and without colons)' {
        InModuleScope PowerGenAI {
            Test-GenAITableRow -Line '| --- | --- |' | Should -Be 'Delimiter'
            Test-GenAITableRow -Line '|:--|--:|'      | Should -Be 'Delimiter'
        }
    }
    It 'returns None for ordinary text and blank lines' {
        InModuleScope PowerGenAI {
            Test-GenAITableRow -Line 'just a sentence' | Should -Be 'None'
            Test-GenAITableRow -Line ''                | Should -Be 'None'
        }
    }
}

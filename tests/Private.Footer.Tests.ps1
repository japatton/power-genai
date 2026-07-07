BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAIFooter' {
    It 'joins present segments with middle dots' {
        InModuleScope PowerGenAI {
            $f = Format-GenAIFooter -Session 'default' -Model 'opus' -Provider 'claude' -GitSpan 'main*' -TaskDone 2 -TaskTotal 4 -Width 80
            $mid = [char]0x00B7
            $f | Should -Be (' default ' + $mid + ' claude:opus ' + $mid + ' main* ' + $mid + ' task 2/4')
        }
    }
    It 'omits empty segments, the stark provider prefix, and the task segment when no task' {
        InModuleScope PowerGenAI {
            $f = Format-GenAIFooter -Session 'default' -Model 'gemini-3.1-pro-preview' -Provider 'stark' -GitSpan '' -TaskDone 0 -TaskTotal 0 -Width 80
            $mid = [char]0x00B7
            $f | Should -Be (' default ' + $mid + ' gemini-3.1-pro-preview')
        }
    }
    It 'ellipsis-truncates to the width' {
        InModuleScope PowerGenAI {
            $f = Format-GenAIFooter -Session ('s' * 60) -Model 'opus' -Provider '' -GitSpan '' -TaskDone 0 -TaskTotal 0 -Width 20
            $f.Length | Should -BeLessOrEqual 20
            $f[-1] | Should -Be ([char]0x2026)
        }
    }
}

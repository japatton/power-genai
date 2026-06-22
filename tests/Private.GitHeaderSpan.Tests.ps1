BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAIGitHeaderSpan' {
    It 'empty span when not a repo' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIGitHeaderSpan -Branch '' -DirtyCount 0 -IsRepo $false
            $s.Text | Should -Be ''
            $s.Role | Should -Be 'header-meta'
        }
    }
    It 'clean span uses the check glyph and glyph-ok role' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIGitHeaderSpan -Branch 'main' -DirtyCount 0 -IsRepo $true
            $s.Text | Should -Be ('git main ' + [char]0x2713)
            $s.Role | Should -Be 'glyph-ok'
        }
    }
    It 'dirty span shows the count and notice-warn role' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIGitHeaderSpan -Branch 'dev' -DirtyCount 3 -IsRepo $true
            $s.Text | Should -Be ('git dev ' + [char]0x25CF + '3')
            $s.Role | Should -Be 'notice-warn'
        }
    }
}

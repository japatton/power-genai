BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Resolve-GenAILineContinuation' {
    It 'continues on a trailing backslash and strips it' {
        InModuleScope PowerGenAI {
            $r = Resolve-GenAILineContinuation -Line 'first part\'
            $r.Continues | Should -BeTrue
            $r.Text | Should -Be 'first part'
        }
    }
    It 'does not continue without a trailing backslash' {
        InModuleScope PowerGenAI {
            $r = Resolve-GenAILineContinuation -Line 'all done'
            $r.Continues | Should -BeFalse
            $r.Text | Should -Be 'all done'
        }
    }
    It 'handles a lone backslash (empty continued text)' {
        InModuleScope PowerGenAI {
            $r = Resolve-GenAILineContinuation -Line '\'
            $r.Continues | Should -BeTrue
            $r.Text | Should -Be ''
        }
    }
    It 'handles empty input' {
        InModuleScope PowerGenAI {
            $r = Resolve-GenAILineContinuation -Line ''
            $r.Continues | Should -BeFalse
            $r.Text | Should -Be ''
        }
    }
}

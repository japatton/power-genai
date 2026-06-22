BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitDiffLine' {
    It 'returns no hunks for identical input' {
        InModuleScope PowerGenAI {
            @(Get-GenAIGitDiffLine -OldLines @('a', 'b') -NewLines @('a', 'b')).Count | Should -Be 0
        }
    }
    It 'shows a replaced middle line with context' {
        InModuleScope PowerGenAI {
            $h = @(Get-GenAIGitDiffLine -OldLines @('a', 'b', 'c') -NewLines @('a', 'x', 'c'))
            ($h | Where-Object { $_ -eq '-b' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq '+x' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq ' a' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq ' c' }).Count | Should -Be 1
            ($h | Where-Object { $_ -like '@@*' }).Count | Should -Be 1
        }
    }
    It 'handles pure additions' {
        InModuleScope PowerGenAI {
            $h = @(Get-GenAIGitDiffLine -OldLines @('a') -NewLines @('a', 'b', 'c'))
            ($h | Where-Object { $_ -eq '+b' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq '+c' }).Count | Should -Be 1
        }
    }
}

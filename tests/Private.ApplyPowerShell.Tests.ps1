BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Test-GenAIApplyPowerShell' {
    It 'accepts valid PowerShell' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIApplyPowerShell -Path 'a.ps1' -Content 'function Foo { param($x) $x + 1 }'
            $r.Ok | Should -BeTrue
            @($r.Errors).Count | Should -Be 0
        }
    }
    It 'rejects broken PowerShell with error messages' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIApplyPowerShell -Path 'a.ps1' -Content 'function Foo { param($x'
            $r.Ok | Should -BeFalse
            @($r.Errors).Count | Should -BeGreaterThan 0
        }
    }
    It 'does not parse non-PowerShell files' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIApplyPowerShell -Path 'notes.txt' -Content 'this is { not ) valid powershell'
            $r.Ok | Should -BeTrue
        }
    }
    It 'also gates .psm1 and .psd1' {
        InModuleScope PowerGenAI {
            (Test-GenAIApplyPowerShell -Path 'm.psm1' -Content 'function {').Ok | Should -BeFalse
            (Test-GenAIApplyPowerShell -Path 'd.psd1' -Content '@{ Name = ').Ok | Should -BeFalse
        }
    }
}

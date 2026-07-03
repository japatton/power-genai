BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Build-GenAIVerifyFixInstruction' {
    It 'includes the goal, step, command, and failure output' {
        InModuleScope PowerGenAI {
            $s = Build-GenAIVerifyFixInstruction -Goal 'ship it' -StepDescription 'add foo' -VerifyCommand './build.ps1 -Task Test' -VerifyOutput 'Assert failed at line 9'
            $s | Should -Match 'ship it'
            $s | Should -Match 'add foo'
            $s | Should -Match ([regex]::Escape('./build.ps1 -Task Test'))
            $s | Should -Match 'Assert failed at line 9'
        }
    }
}

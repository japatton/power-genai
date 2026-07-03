BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Test-GenAIVerifyGate' {
    BeforeEach { $script:savedFlag = $env:POWERGENAI_ENABLE_VERIFY }
    AfterEach  { $env:POWERGENAI_ENABLE_VERIFY = $script:savedFlag }
    It 'blocks with reason env when the flag is unset' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = ''
            $r = Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = 'x' }
            $r.Allowed | Should -BeFalse; $r.Reason | Should -Be 'env'
        }
    }
    It 'blocks with reason task when the task is not verify-enabled' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            $r = Test-GenAIVerifyGate -Task @{ VerifyEnabled = $false; VerifyCommand = 'x' }
            $r.Allowed | Should -BeFalse; $r.Reason | Should -Be 'task'
        }
    }
    It 'blocks with reason nocmd when there is no verify command' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            $r = Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = '' }
            $r.Allowed | Should -BeFalse; $r.Reason | Should -Be 'nocmd'
        }
    }
    It 'allows when all three conditions hold' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '1'
            (Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = './build.ps1' }).Allowed | Should -BeTrue
        }
    }
    It 'treats off/0/false as disabled' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_ENABLE_VERIFY = '0'
            (Test-GenAIVerifyGate -Task @{ VerifyEnabled = $true; VerifyCommand = 'x' }).Reason | Should -Be 'env'
        }
    }
}

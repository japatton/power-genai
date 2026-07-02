BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITaskStepStatus' {
    BeforeEach {
        $script:seed = @(
            @{ Index = 0; Description = 'a'; Status = 'pending'; Result = '' }
            @{ Index = 1; Description = 'b'; Status = 'pending'; Result = '' }
        )
    }
    It 'updates only the matching step status' {
        InModuleScope PowerGenAI -Parameters @{ seed = $script:seed } {
            $out = Set-GenAITaskStepStatus -Steps $seed -Index 1 -Status 'done'
            ($out | Where-Object { $_.Index -eq 1 }).Status | Should -Be 'done'
            ($out | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'pending'
        }
    }
    It 'sets Result when supplied and keeps it when omitted' {
        InModuleScope PowerGenAI -Parameters @{ seed = $script:seed } {
            $withResult = Set-GenAITaskStepStatus -Steps $seed -Index 0 -Status 'done' -Result 'applied: a.ps1'
            ($withResult | Where-Object { $_.Index -eq 0 }).Result | Should -Be 'applied: a.ps1'
            $noResult = Set-GenAITaskStepStatus -Steps $seed -Index 0 -Status 'skipped'
            ($noResult | Where-Object { $_.Index -eq 0 }).Result | Should -Be ''
        }
    }
    It 'does not mutate the input array' {
        InModuleScope PowerGenAI -Parameters @{ seed = $script:seed } {
            $null = Set-GenAITaskStepStatus -Steps $seed -Index 0 -Status 'done'
        }
        ($script:seed | Where-Object { $_.Index -eq 0 }).Status | Should -Be 'pending'
    }
    It 'is a no-op on an unknown Index (all steps unchanged)' {
        InModuleScope PowerGenAI -Parameters @{ seed = $script:seed } {
            $out = Set-GenAITaskStepStatus -Steps $seed -Index 99 -Status 'done'
            @($out | Where-Object { $_.Status -ne 'pending' }).Count | Should -Be 0
            @($out).Count | Should -Be 2
        }
    }
}

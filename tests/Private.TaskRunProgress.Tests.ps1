BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAITaskRunProgress' {
    It 'formats a step header with position and description' {
        InModuleScope PowerGenAI {
            $s = Format-GenAITaskRunProgress -Kind 'step' -StepNumber 3 -Total 7 -Description 'update the manifest'
            $s | Should -Match '\[3/7\]'
            $s | Should -Match 'update the manifest'
        }
    }
    It 'uses the panel active glyph and drops the redundant "Step n:" label (exact string)' {
        InModuleScope PowerGenAI {
            $s = Format-GenAITaskRunProgress -Kind 'step' -StepNumber 3 -Total 7 -Description 'update the manifest'
            $s | Should -BeExactly (([char]0x25B8) + ' [3/7] update the manifest')
        }
    }
    It 'formats the complete summary' {
        InModuleScope PowerGenAI {
            Format-GenAITaskRunProgress -Kind 'summary' -Done 7 -StopReason 'complete' | Should -Match 'complete'
        }
    }
    It 'formats the failed summary with the stop step and a resume hint' {
        InModuleScope PowerGenAI {
            $s = Format-GenAITaskRunProgress -Kind 'summary' -Done 2 -StopReason 'failed' -StopStep 3
            $s | Should -Match 'step 3'
            $s | Should -Match '/task run all'
        }
    }
    It 'formats the max summary with a resume hint' {
        InModuleScope PowerGenAI {
            Format-GenAITaskRunProgress -Kind 'summary' -Done 2 -StopReason 'max' | Should -Match '/task run all'
        }
    }
    It 'formats the declined summary' {
        InModuleScope PowerGenAI {
            Format-GenAITaskRunProgress -Kind 'summary' -Done 1 -StopReason 'declined' -StopStep 2 | Should -Match 'declined'
        }
    }
    It 'formats the paused summary with the stop step and a resume hint' {
        InModuleScope PowerGenAI {
            $s = Format-GenAITaskRunProgress -Kind 'summary' -Done 2 -StopReason 'paused' -StopStep 3
            $s | Should -Match 'step 3'
            $s | Should -Match '/task run all'
        }
    }
}

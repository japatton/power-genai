BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIRecall (/recall)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'pester-pin'; Type = 'project'; Description = 'suite needs five'; Triggers = @('pester'); Body = 'pin to Pester 5'; Source = 'human'; Scope = 'workspace' }
            )
            $script:genAIRecallForced = @()
        }
    }
    It 'registers the recall slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('recall') | Should -BeTrue
            $script:GenAISlashCommands['recall'].Type | Should -Be 'Action'
        }
    }
    It 'queues a known fact for the next turn' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            @($script:genAIRecallForced) | Should -Contain 'pester-pin'
        }
    }
    It 'reports an actionable error and queues nothing for an unknown name' {
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Invoke-GenAIRecall -CommandInput 'ghost'
            @($script:genAIRecallForced).Count | Should -Be 0
            ($said -join "`n") | Should -Match 'No memory named'
        }
    }
    It 'does not queue the same fact twice' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            @($script:genAIRecallForced).Count | Should -Be 1
        }
    }
    It 'bare recall lists what is queued' {
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAIRecallForced = @('pester-pin')
            Invoke-GenAIRecall -CommandInput ''
            ($said -join "`n") | Should -Match 'pester-pin'
        }
    }
    It 'is consumed by the next recall computation and not the one after' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            Update-GenAIRecallBlock -UserText 'totally unrelated' -AssistantText ''
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
            Update-GenAIRecallBlock -UserText 'totally unrelated' -AssistantText ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
}

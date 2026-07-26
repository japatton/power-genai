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
    It 'clear empties the queue and names what it dropped' {
        # /attach has a clear; a queued recall was otherwise uncancellable, and would go on to spend up
        # to 6000 characters of the standing prompt on a fact the user changed their mind about.
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            @($script:genAIRecallForced).Count | Should -Be 1
            Invoke-GenAIRecall -CommandInput 'clear'
            @($script:genAIRecallForced).Count | Should -Be 0
            ($said -join "`n") | Should -Match 'cleared: pester-pin'
        }
    }
    It 'clear on an empty queue says so instead of erroring' {
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            { Invoke-GenAIRecall -CommandInput 'clear' } | Should -Not -Throw
            @($script:genAIRecallForced).Count | Should -Be 0
            ($said -join "`n") | Should -Match 'Nothing was queued'
        }
    }
    It 'clear does not report a missing memory named clear' {
        # `clear` is matched before the store lookup, so it must never fall through to the
        # "No memory named 'clear'" path.
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Invoke-GenAIRecall -CommandInput 'CLEAR'
            ($said -join "`n") | Should -Not -Match 'No memory named'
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
    It 'queues the canonical stored name on a case-mismatched lookup and actually round-trips through force-selection' {
        # -eq is ordinal-ignorecase, so 'Pester-Pin' matches the stored 'pester-pin' record - but the
        # -Force set consumed by Select-GenAIRecalledMemory is a default (case-SENSITIVE) HashSet, so
        # queuing the user's raw casing would silently never match during force-selection even though
        # the confirmation message claims success. Prove the round trip, not just the queue contents.
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'Pester-Pin'
            # -Contain/-Be are case-INSENSITIVE in Pester (mirroring PowerShell's own -contains/-eq),
            # so they cannot prove which casing actually landed in the queue - use -BeExactly (ordinal)
            # on the single queued entry instead.
            @($script:genAIRecallForced).Count | Should -Be 1
            [string]@($script:genAIRecallForced)[0] | Should -BeExactly 'pester-pin'

            $chosen = @(Select-GenAIRecalledMemory -Memories @($script:GenAIMemory) `
                -UserText 'totally unrelated' -AssistantText '' -Force @($script:genAIRecallForced))
            $chosen.Count | Should -Be 1
            [string]$chosen[0].Name | Should -BeExactly 'pester-pin'
        }
    }
    It 'a mismatched-case queue entry does not block a later correctly-cased recall as a duplicate' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'Pester-Pin'
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            @($script:genAIRecallForced).Count | Should -Be 1
            @($script:genAIRecallForced) | Should -Contain 'pester-pin'
        }
    }
}

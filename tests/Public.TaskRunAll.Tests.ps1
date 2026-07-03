BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAITaskRunAll' {
    BeforeEach {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $rec = New-GenAITaskRecord -Name 'r1' -Goal 'g' -WorkingDir $TestDrive -Now '2026-07-03T00:00:00'
            $rec.Status = 'active'
            $rec.Steps = @(
                @{ Index = 0; Description = 'a'; Status = 'pending'; Result = '' }
                @{ Index = 1; Description = 'b'; Status = 'pending'; Result = '' }
                @{ Index = 2; Description = 'c'; Status = 'pending'; Result = '' }
            )
            $script:genAITaskActive = $rec
        }
    }
    It 'advances through every step then stops (complete)' {
        InModuleScope PowerGenAI {
            $script:nq = [System.Collections.Queue]::new()
            $script:nq.Enqueue($script:genAITaskActive.Steps[0]); $script:nq.Enqueue($script:genAITaskActive.Steps[1]); $script:nq.Enqueue($script:genAITaskActive.Steps[2]); $script:nq.Enqueue($null)
            Mock Get-GenAINextTaskStep { if ($script:nq.Count) { $script:nq.Dequeue() } else { $null } }
            Mock Invoke-GenAITaskStep { 'applied' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 3 -Exactly
        }
    }
    It 'stops at the first failed step' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }
            Mock Invoke-GenAITaskStep { 'failed' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 1 -Exactly
        }
    }
    It 'stops when you decline' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }
            Mock Invoke-GenAITaskStep { 'declined' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 1 -Exactly
        }
    }
    It 'stops on a paused outcome' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }
            Mock Invoke-GenAITaskStep { 'paused' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 1 -Exactly
        }
    }
    It 'continues past a skip' {
        InModuleScope PowerGenAI {
            $script:nq = [System.Collections.Queue]::new()
            $script:nq.Enqueue($script:genAITaskActive.Steps[0]); $script:nq.Enqueue($script:genAITaskActive.Steps[1]); $script:nq.Enqueue($null)
            Mock Get-GenAINextTaskStep { if ($script:nq.Count) { $script:nq.Dequeue() } else { $null } }
            Mock Invoke-GenAITaskStep { 'skipped' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 2 -Exactly
        }
    }
    It 'respects -Max (does at most N steps)' {
        InModuleScope PowerGenAI {
            Mock Get-GenAINextTaskStep { $script:genAITaskActive.Steps[0] }   # always actionable
            Mock Invoke-GenAITaskStep { 'applied' }
            Invoke-GenAITaskRunAll -Max 2
            Should -Invoke Invoke-GenAITaskStep -Times 2 -Exactly
        }
    }
    It 'does nothing when there are no steps' {
        InModuleScope PowerGenAI {
            $t = $script:genAITaskActive; $t.Steps = @(); $script:genAITaskActive = $t
            Mock Invoke-GenAITaskStep { 'applied' }
            Invoke-GenAITaskRunAll -Max 0
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
}

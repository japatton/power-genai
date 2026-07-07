BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Test-GenAITuiInterrupt' {
    # The raw-event hashtables mirror the real Read-GenAITuiEvent field names
    # (Kind/KeyDown/VirtualKey/Char/Ctrl/... - survey Q4). Esc = Key + KeyDown + vk27.

    It 'returns $true on Esc after draining, requeuing the earlier key ([keyA, Esc])' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ PendingEvents = [System.Collections.Generic.Queue[object]]::new() }
            $script:evSeq = [System.Collections.Generic.Queue[object]]::new()
            $script:evSeq.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 65; Char = 'a' })
            $script:evSeq.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 27 })
            Mock Read-GenAITuiEvent { if ($script:evSeq.Count -gt 0) { $script:evSeq.Dequeue() } else { $null } }

            $r = Test-GenAITuiInterrupt

            $r | Should -BeTrue
            $q = $script:genAITuiState.PendingEvents
            $q.Count | Should -Be 1
            $q.ToArray()[0].VirtualKey | Should -Be 65
        }
    }

    It 'returns $false when the poll drains empty, requeuing every event in order ([mouse, keyB, $null])' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ PendingEvents = [System.Collections.Generic.Queue[object]]::new() }
            $script:evSeq = [System.Collections.Generic.Queue[object]]::new()
            $script:evSeq.Enqueue(@{ Kind = 'Mouse'; MouseX = 5; MouseY = 3; MouseButton = 1 })
            $script:evSeq.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 66; Char = 'b' })
            Mock Read-GenAITuiEvent { if ($script:evSeq.Count -gt 0) { $script:evSeq.Dequeue() } else { $null } }

            $r = Test-GenAITuiInterrupt

            $r | Should -BeFalse
            $arr = $script:genAITuiState.PendingEvents.ToArray()
            $arr.Count | Should -Be 2
            $arr[0].Kind | Should -Be 'Mouse'
            $arr[1].VirtualKey | Should -Be 66
        }
    }

    It 'returns $true immediately on a leading Esc, requeuing nothing' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ PendingEvents = [System.Collections.Generic.Queue[object]]::new() }
            $script:evSeq = [System.Collections.Generic.Queue[object]]::new()
            $script:evSeq.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 27 })
            $script:evSeq.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 67; Char = 'c' })
            Mock Read-GenAITuiEvent { if ($script:evSeq.Count -gt 0) { $script:evSeq.Dequeue() } else { $null } }

            $r = Test-GenAITuiInterrupt

            $r | Should -BeTrue
            $script:genAITuiState.PendingEvents.Count | Should -Be 0
        }
    }

    It 'returns $false with zero reader calls when the TUI is inactive' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = $null
            Mock Read-GenAITuiEvent { $null }

            $r = Test-GenAITuiInterrupt

            $r | Should -BeFalse
            Should -Invoke Read-GenAITuiEvent -Times 0 -Exactly
        }
    }

    It 'does not trigger on a vk27 key-up event; it is requeued like any other event' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ PendingEvents = [System.Collections.Generic.Queue[object]]::new() }
            $script:evSeq = [System.Collections.Generic.Queue[object]]::new()
            $script:evSeq.Enqueue(@{ Kind = 'Key'; KeyDown = $false; VirtualKey = 27 })
            Mock Read-GenAITuiEvent { if ($script:evSeq.Count -gt 0) { $script:evSeq.Dequeue() } else { $null } }

            $r = Test-GenAITuiInterrupt

            $r | Should -BeFalse
            $q = $script:genAITuiState.PendingEvents
            $q.Count | Should -Be 1
            $q.ToArray()[0].VirtualKey | Should -Be 27
        }
    }

    It 'lazily creates PendingEvents when the state hashtable lacks the queue' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{}
            $script:evSeq = [System.Collections.Generic.Queue[object]]::new()
            $script:evSeq.Enqueue(@{ Kind = 'Mouse'; MouseX = 1; MouseY = 1 })
            Mock Read-GenAITuiEvent { if ($script:evSeq.Count -gt 0) { $script:evSeq.Dequeue() } else { $null } }

            $r = Test-GenAITuiInterrupt

            $r | Should -BeFalse
            $script:genAITuiState.PendingEvents | Should -Not -BeNullOrEmpty
            $script:genAITuiState.PendingEvents.Count | Should -Be 1
        }
    }
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITask (/task)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:taskRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAITaskPath { $script:taskRoot }
            Mock Write-Host { }
            $script:genAITaskActive = $null
            $script:genAITuiState = $null
            $script:genAISessionWorkingDir = $TestDrive
            $script:genAIActiveModel = 'test-model'
        }
    }
    It 'new creates, selects, and persists a task (prompting for goal/dir/verify)' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new()
            $script:pq.Enqueue('build a /foo command')   # goal
            $script:pq.Enqueue('')                        # working dir -> default
            $script:pq.Enqueue('./build.ps1 -Task Test')  # verify command
            $script:pq.Enqueue('')                        # allow running verify later? -> decline (default)
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }

            Set-GenAITask -CommandInput 'new mytask'

            $script:genAITaskActive | Should -Not -BeNullOrEmpty
            $script:genAITaskActive.Name | Should -Be 'mytask'
            $script:genAITaskActive.Goal | Should -Be 'build a /foo command'
            $script:genAITaskActive.VerifyCommand | Should -Be './build.ps1 -Task Test'
            $script:genAITaskActive.Status | Should -Be 'active'
            (Import-GenAITask -Name 'mytask' -Root $script:taskRoot) | Should -Not -BeNullOrEmpty
        }
    }
    It 'switch activates an existing task' {
        InModuleScope PowerGenAI {
            Save-GenAITask -Root $script:taskRoot -Task (New-GenAITaskRecord -Name 'other' -Goal 'g' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00')
            Set-GenAITask -CommandInput 'switch other'
            $script:genAITaskActive.Name | Should -Be 'other'
        }
    }
    It 'switch to a non-terminal task activates it and demotes the previously-active task to paused' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $b = New-GenAITaskRecord -Name 'b' -Goal 'gb' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $b.Status = 'paused'
            Save-GenAITask -Root $script:taskRoot -Task $b

            Set-GenAITask -CommandInput 'switch b'

            $script:genAITaskActive.Name | Should -Be 'b'
            (Import-GenAITask -Name 'b' -Root $script:taskRoot).Status | Should -Be 'active'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'paused'
        }
    }
    It 'switch to a terminal (done) task selects it for viewing and leaves the active task untouched' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $d = New-GenAITaskRecord -Name 'd' -Goal 'gd' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $d.Status = 'done'
            Save-GenAITask -Root $script:taskRoot -Task $d

            Set-GenAITask -CommandInput 'switch d'

            $script:genAITaskActive.Name | Should -Be 'd'
            (Import-GenAITask -Name 'd' -Root $script:taskRoot).Status | Should -Be 'done'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'active'
        }
    }
    It 'new while another task is active demotes the previous active task to paused' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a

            $script:pq = [System.Collections.Queue]::new()
            $script:pq.Enqueue('goal for b'); $script:pq.Enqueue(''); $script:pq.Enqueue('')
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }

            Set-GenAITask -CommandInput 'new b'

            $script:genAITaskActive.Name | Should -Be 'b'
            $script:genAITaskActive.Status | Should -Be 'active'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'paused'
        }
    }
    It 'writes an auto-paused audit record for the demoted task' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $b = New-GenAITaskRecord -Name 'b' -Goal 'gb' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $b.Status = 'paused'
            Save-GenAITask -Root $script:taskRoot -Task $b

            Set-GenAITask -CommandInput 'switch b'

            $safe = ConvertTo-GenAITaskSafeName -Name 'a'
            $auditPath = Join-Path (Join-Path $script:taskRoot $safe) 'task-audit.jsonl'
            (Get-Content -LiteralPath $auditPath -Raw) | Should -Match 'auto-paused'
        }
    }
    It 'switching to the already-active task leaves it active with no spurious demotion' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a

            Set-GenAITask -CommandInput 'switch a'

            $script:genAITaskActive.Name | Should -Be 'a'
            $script:genAITaskActive.Status | Should -Be 'active'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'active'
        }
    }
    It 'resume enforces single-active: activating the selected task demotes any other active task' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $b = New-GenAITaskRecord -Name 'b' -Goal 'gb' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $b.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $b

            $script:genAITaskActive = Import-GenAITask -Name 'b' -Root $script:taskRoot
            Set-GenAITask -CommandInput 'pause'
            Set-GenAITask -CommandInput 'resume'

            $script:genAITaskActive.Name | Should -Be 'b'
            $script:genAITaskActive.Status | Should -Be 'active'
            (Import-GenAITask -Name 'b' -Root $script:taskRoot).Status | Should -Be 'active'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'paused'
        }
    }
    It 'pause sets the active task status to paused and persists it' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new t1'
            Set-GenAITask -CommandInput 'pause'
            $script:genAITaskActive.Status | Should -Be 'paused'
            (Import-GenAITask -Name 't1' -Root $script:taskRoot).Status | Should -Be 'paused'
        }
    }
    It 'rm deletes a task after confirmation' {
        InModuleScope PowerGenAI {
            Save-GenAITask -Root $script:taskRoot -Task (New-GenAITaskRecord -Name 'gone' -Goal 'g' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00')
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAITask -CommandInput 'rm gone'
            (Import-GenAITask -Name 'gone' -Root $script:taskRoot) | Should -BeNullOrEmpty
        }
    }
    It 'switch to an unknown task does not change the active task' {
        InModuleScope PowerGenAI {
            Set-GenAITask -CommandInput 'switch missing'
            $script:genAITaskActive | Should -BeNullOrEmpty
        }
    }
    It 'verify enable sets the task VerifyEnabled flag and persists it' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            Set-GenAITask -CommandInput 'verify enable'
            (Import-GenAITask -Name 'vtask' -Root $script:taskRoot).VerifyEnabled | Should -BeTrue
        }
    }
    It 'verify disable clears the flag' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            Set-GenAITask -CommandInput 'verify enable'
            Set-GenAITask -CommandInput 'verify disable'
            (Import-GenAITask -Name 'vtask' -Root $script:taskRoot).VerifyEnabled | Should -BeFalse
        }
    }
    It 'bare verify delegates to Invoke-GenAITaskVerify' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            Mock Invoke-GenAITaskVerify { $true }
            Set-GenAITask -CommandInput 'verify'
            Should -Invoke Invoke-GenAITaskVerify -Times 1
        }
    }
    It 'new records verifyEnabled in the created audit when verify is enabled' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new()
            $script:pq.Enqueue('g'); $script:pq.Enqueue(''); $script:pq.Enqueue('./build.ps1 -Task Test'); $script:pq.Enqueue('y')
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            $audit = Join-Path (Join-Path $script:taskRoot (ConvertTo-GenAITaskSafeName -Name 'vtask')) 'task-audit.jsonl'
            (Get-Content -LiteralPath $audit -Raw) | Should -Match '"verifyEnabled":true'
        }
    }
    It 'verify with an unknown argument does not run verify' {
        InModuleScope PowerGenAI {
            $script:pq = [System.Collections.Queue]::new(); 'g','','' | ForEach-Object { $script:pq.Enqueue($_) }
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }
            Set-GenAITask -CommandInput 'new vtask'
            Mock Invoke-GenAITaskVerify { $true }
            Set-GenAITask -CommandInput 'verify enalbe'
            Should -Invoke Invoke-GenAITaskVerify -Times 0 -Exactly
        }
    }
    It 'run all routes to the driver with -Max 0' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAITaskRunAll { }
            Mock Invoke-GenAITaskStep { 'none' }
            Set-GenAITask -CommandInput 'run all'
            Should -Invoke Invoke-GenAITaskRunAll -Times 1 -Exactly -ParameterFilter { $Max -eq 0 }
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
    It 'run <n> routes to the driver with -Max n' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAITaskRunAll { }
            Mock Invoke-GenAITaskStep { 'none' }
            Set-GenAITask -CommandInput 'run 3'
            Should -Invoke Invoke-GenAITaskRunAll -Times 1 -Exactly -ParameterFilter { $Max -eq 3 }
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
    It 'bare run routes to a single step, not the driver' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAITaskRunAll { }
            Mock Invoke-GenAITaskStep { 'none' }
            Set-GenAITask -CommandInput 'run'
            Should -Invoke Invoke-GenAITaskStep -Times 1 -Exactly
            Should -Invoke Invoke-GenAITaskRunAll -Times 0 -Exactly
        }
    }
    It 'run 0 is rejected (neither the driver nor a step runs)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAITaskRunAll { }
            Mock Invoke-GenAITaskStep { 'none' }
            Set-GenAITask -CommandInput 'run 0'
            Should -Invoke Invoke-GenAITaskRunAll -Times 0 -Exactly
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
    It 'run with an out-of-range count is rejected, not thrown' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAITaskRunAll { }
            { Set-GenAITask -CommandInput 'run 99999999999' } | Should -Not -Throw
            Should -Invoke Invoke-GenAITaskRunAll -Times 0 -Exactly
        }
    }
    It 'run with an unknown argument is rejected' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAITaskRunAll { }
            Mock Invoke-GenAITaskStep { 'none' }
            Set-GenAITask -CommandInput 'run bogus'
            Should -Invoke Invoke-GenAITaskRunAll -Times 0 -Exactly
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
    It '/task show prints 1-based step numbers' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 'demo'; Goal = 'g'; WorkingDir = '.'; Status = 'active'; VerifyCommand = ''
                Steps = @(
                    @{ Index = 0; Description = 'first';  Status = 'pending' }
                    @{ Index = 1; Description = 'second'; Status = 'pending' }
                )
            }
            # /task show resolves the task by name via Import-GenAITask (a disk read); return the in-memory active task.
            Mock Import-GenAITask { $script:genAITaskActive }
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }
            Set-GenAITask -CommandInput 'show'
            ($script:shown -join "`n") | Should -Match '1\s+\[pending\] first'
            ($script:shown -join "`n") | Should -Match '2\s+\[pending\] second'
            ($script:shown -join "`n") | Should -Not -Match '0\s+\[pending\] first'
        }
    }
    It 'panel while the sidebar shows SESSIONS switches it to task mode (does not hide it)' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ SessionPanel = @{ Visible = $true; Focused = $true }; SidebarMode = 'session' }
            Set-GenAITask -CommandInput 'panel'
            $script:genAITuiState.SessionPanel.Visible | Should -BeTrue
            $script:genAITuiState.SidebarMode | Should -Be 'task'
            $script:genAITuiState.SessionPanel.Focused | Should -BeFalse
        }
    }
    It 'panel while already showing the task panel hides the sidebar' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ SessionPanel = @{ Visible = $true; Focused = $false }; SidebarMode = 'task' }
            Set-GenAITask -CommandInput 'panel'
            $script:genAITuiState.SessionPanel.Visible | Should -BeFalse
        }
    }
    It 'panel while the sidebar is hidden shows it in task mode' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ SessionPanel = @{ Visible = $false; Focused = $false }; SidebarMode = 'session' }
            Set-GenAITask -CommandInput 'panel'
            $script:genAITuiState.SessionPanel.Visible | Should -BeTrue
            $script:genAITuiState.SidebarMode | Should -Be 'task'
        }
    }
    It '/task run refuses on a done task with the reopen hint (A3)' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{ Name = 'dn'; Status = 'done'; Goal = 'g'; WorkingDir = $TestDrive; Steps = @(@{ Index = 0; Description = 's'; Status = 'pending' }) }
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }
            Mock Invoke-GenAITaskStep { 'none' }
            Mock Invoke-GenAITaskRunAll { }
            Set-GenAITask -CommandInput 'run'
            ($script:shown -join "`n") | Should -Match "Task 'dn' is done"
            ($script:shown -join "`n") | Should -Match '/task resume'
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
            Should -Invoke Invoke-GenAITaskRunAll -Times 0 -Exactly
        }
    }
    It '/task run all and /task run <n> also refuse on a terminal task (A3)' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{ Name = 'dn'; Status = 'abandoned'; Goal = 'g'; WorkingDir = $TestDrive; Steps = @(@{ Index = 0; Description = 's'; Status = 'pending' }) }
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAITaskRunAll { }
            Mock Invoke-GenAITaskStep { 'none' }
            Set-GenAITask -CommandInput 'run all'
            Set-GenAITask -CommandInput 'run 3'
            Should -Invoke Invoke-GenAITaskRunAll -Times 0 -Exactly
            Should -Invoke Invoke-GenAITaskStep -Times 0 -Exactly
        }
    }
    It '/task plan and /task pause refuse on an abandoned task (A3)' {
        InModuleScope PowerGenAI {
            $r = New-GenAITaskRecord -Name 'ab' -Goal 'g' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $r.Status = 'abandoned'
            Save-GenAITask -Root $script:taskRoot -Task $r
            $script:genAITaskActive = Import-GenAITask -Name 'ab' -Root $script:taskRoot
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }
            Mock Read-GenAIPrompt { '' }
            Mock Invoke-GenAIBuildCall { '[]' }
            Set-GenAITask -CommandInput 'plan'
            Set-GenAITask -CommandInput 'pause'
            ($script:shown -join "`n") | Should -Match "Task 'ab' is abandoned"
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
            # pause must NOT revive a terminal task
            (Import-GenAITask -Name 'ab' -Root $script:taskRoot).Status | Should -Be 'abandoned'
        }
    }
    It '/task switch to a done task appends the view-only note (A3)' {
        InModuleScope PowerGenAI {
            $d = New-GenAITaskRecord -Name 'dd' -Goal 'g' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $d.Status = 'done'
            Save-GenAITask -Root $script:taskRoot -Task $d
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }
            Set-GenAITask -CommandInput 'switch dd'
            ($script:shown -join "`n") | Should -Match 'view-only'
            ($script:shown -join "`n") | Should -Match '/task resume'
            $script:genAITaskActive.Name | Should -Be 'dd'
            (Import-GenAITask -Name 'dd' -Root $script:taskRoot).Status | Should -Be 'done'
        }
    }
    It 'activating a task prints the auto-paused name when another was active (A4b)' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $b = New-GenAITaskRecord -Name 'b' -Goal 'gb' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $b.Status = 'paused'
            Save-GenAITask -Root $script:taskRoot -Task $b
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }
            Set-GenAITask -CommandInput 'switch b'
            ($script:shown -join "`n") | Should -Match "auto-paused 'a'"
        }
    }
    It '/task usage text describes run <n> as a step count (A5)' {
        InModuleScope PowerGenAI {
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }
            Set-GenAITask -CommandInput 'run bogus'
            ($script:shown -join "`n") | Should -Match 'up to <n> steps'
        }
    }
    It 'registers the /task command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('task') | Should -BeTrue }
    }
}

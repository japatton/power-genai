BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiTaskSnapshot' {
    AfterEach { InModuleScope PowerGenAI { $script:genAITaskActive = $null } }

    It 'returns $null when no task is active' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Get-GenAITuiTaskSnapshot | Should -BeNullOrEmpty
        }
    }
    It 'projects name/status/progress and 1-based step numbers' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 'refactor-auth'; Status = 'active'
                Steps = @(
                    @{ Index = 0; Description = 'add tests';   Status = 'done' }
                    @{ Index = 1; Description = 'wire config'; Status = 'active' }
                    @{ Index = 2; Description = 'update docs'; Status = 'pending' }
                    @{ Index = 3; Description = 'verify';      Status = 'skipped' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            $snap.Name | Should -Be 'refactor-auth'
            $snap.Status | Should -Be 'active'
            $snap.Total | Should -Be 4
            $snap.Done | Should -Be 2            # done + skipped
            $snap.Steps[0].Num | Should -Be 1
            $snap.Steps[1].Num | Should -Be 2
            $snap.Steps[1].Desc | Should -Be 'wire config'
            $snap.Steps[1].Status | Should -Be 'active'
        }
    }
    It 'derives the running step: task active + all pending -> Steps[0] active, Steps[1] pending' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 't'; Status = 'active'
                Steps = @(
                    @{ Index = 0; Description = 's0'; Status = 'pending' }
                    @{ Index = 1; Description = 's1'; Status = 'pending' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            $snap.Steps[0].Status | Should -Be 'active'
            $snap.Steps[1].Status | Should -Be 'pending'
        }
    }
    It 'derives the first PENDING step as active (skipping done) and keeps the real Done count' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 't'; Status = 'active'
                Steps = @(
                    @{ Index = 0; Description = 's0'; Status = 'done' }
                    @{ Index = 1; Description = 's1'; Status = 'pending' }
                    @{ Index = 2; Description = 's2'; Status = 'pending' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            $snap.Steps[0].Status | Should -Be 'done'
            $snap.Steps[1].Status | Should -Be 'active'
            $snap.Steps[2].Status | Should -Be 'pending'
            $snap.Done | Should -Be 1
        }
    }
    It 'does not mask a failed next step as active' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 't'; Status = 'active'
                Steps = @(
                    @{ Index = 0; Description = 's0'; Status = 'done' }
                    @{ Index = 1; Description = 's1'; Status = 'failed' }
                    @{ Index = 2; Description = 's2'; Status = 'pending' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            @($snap.Steps | Where-Object { $_.Status -eq 'active' }).Count | Should -Be 0
            $snap.Steps[1].Status | Should -Be 'failed'
        }
    }
    It 'derives no active step when the task itself is not active (paused)' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 't'; Status = 'paused'
                Steps = @(
                    @{ Index = 0; Description = 's0'; Status = 'pending' }
                    @{ Index = 1; Description = 's1'; Status = 'pending' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            @($snap.Steps | Where-Object { $_.Status -eq 'active' }).Count | Should -Be 0
            $snap.Steps[0].Status | Should -Be 'pending'
        }
    }
}

Describe 'Format-GenAITaskSidebar' {
    It 'emits exactly -Height rows and a TASK title' {
        InModuleScope PowerGenAI {
            $rows = Format-GenAITaskSidebar -Task $null -Width 20 -Height 8
            @($rows).Count | Should -Be 8
            $rows[0].Text.Trim() | Should -Be 'TASK'
            $rows[0].Color | Should -Be 'header-title'
        }
    }
    It 'shows the no-active-task hint when Task is $null' {
        InModuleScope PowerGenAI {
            $rows = Format-GenAITaskSidebar -Task $null -Width 24 -Height 6
            ($rows.Text -join '|') | Should -Match 'no active task'
        }
    }
    It 'renders name, progress, and per-step glyphs (1-based)' {
        InModuleScope PowerGenAI {
            $task = @{
                Name = 'refactor'; Status = 'active'; Done = 1; Total = 3
                Steps = @(
                    @{ Num = 1; Desc = 'add tests';  Status = 'done' }
                    @{ Num = 2; Desc = 'wire cfg';   Status = 'active' }
                    @{ Num = 3; Desc = 'docs';       Status = 'pending' }
                )
            }
            $rows = Format-GenAITaskSidebar -Task $task -Width 24 -Height 10
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match 'refactor'
            $joined | Should -Match 'active . 1/3 done'      # ' · ' is [char]0x00B7
            $joined | Should -Match ([char]0x2713 + ' 1 add tests')   # done
            $joined | Should -Match ([char]0x25B8 + ' 2 wire cfg')    # active
            $joined | Should -Match ([char]0x2022 + ' 3 docs')       # pending
            # done step is colored glyph-ok
            ($rows | Where-Object { $_.Text -match 'add tests' }).Color | Should -Be 'glyph-ok'
        }
    }
    It 'centers the window on the active step and reports +N more when steps overflow' {
        InModuleScope PowerGenAI {
            $steps = 1..10 | ForEach-Object { @{ Num = $_; Desc = "s$_"; Status = ($(if ($_ -eq 7) { 'active' } else { 'pending' })) } }
            $task = @{ Name = 't'; Status = 'active'; Done = 0; Total = 10; Steps = @($steps) }
            $rows = Format-GenAITaskSidebar -Task $task -Width 20 -Height 8   # 4 header rows -> 4 step rows region
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match ([char]0x25B8 + ' 7 s7')   # active step 7 is visible
            $joined | Should -Match '\+\d+ more'
            @($rows).Count | Should -Be 8
        }
    }
    It 'marks no rows Inverse by defaults (view-only back-compat)' {
        InModuleScope PowerGenAI {
            $task = @{ Name = 't'; Status = 'active'; Done = 0; Total = 2
                Steps = @(@{ Num = 1; Desc = 'a'; Status = 'active' }, @{ Num = 2; Desc = 'b'; Status = 'pending' }) }
            $rows = Format-GenAITaskSidebar -Task $task -Width 24 -Height 10
            @($rows | Where-Object { $_.Inverse }).Count | Should -Be 0
        }
    }
    It 'marks the selected step row Inverse when focused' {
        InModuleScope PowerGenAI {
            $task = @{ Name = 't'; Status = 'active'; Done = 0; Total = 3
                Steps = @(
                    @{ Num = 1; Desc = 'a'; Status = 'done' }
                    @{ Num = 2; Desc = 'b'; Status = 'active' }
                    @{ Num = 3; Desc = 'c'; Status = 'pending' }
                ) }
            $rows = Format-GenAITaskSidebar -Task $task -Selected 2 -Focused $true -Width 24 -Height 10
            $inv = @($rows | Where-Object { $_.Inverse })
            $inv.Count | Should -Be 1
            $inv[0].Text | Should -Match ' 3 c'
        }
    }
    It 'does not mark any row Inverse when a selection is set but not focused' {
        InModuleScope PowerGenAI {
            $task = @{ Name = 't'; Status = 'active'; Done = 0; Total = 3
                Steps = @(
                    @{ Num = 1; Desc = 'a'; Status = 'done' }
                    @{ Num = 2; Desc = 'b'; Status = 'active' }
                    @{ Num = 3; Desc = 'c'; Status = 'pending' }
                ) }
            $rows = Format-GenAITaskSidebar -Task $task -Selected 2 -Focused $false -Width 24 -Height 10
            @($rows | Where-Object { $_.Inverse }).Count | Should -Be 0
        }
    }
    It 'biases the overflow window to keep the SELECTED step visible when focused' {
        InModuleScope PowerGenAI {
            $steps = 1..10 | ForEach-Object { @{ Num = $_; Desc = "s$_"; Status = ($(if ($_ -eq 7) { 'active' } else { 'pending' })) } }
            $task = @{ Name = 't'; Status = 'active'; Done = 0; Total = 10; Steps = @($steps) }
            # Unfocused: window centers on the active step 7 (baseline).
            (($(Format-GenAITaskSidebar -Task $task -Width 20 -Height 8).Text) -join "`n") | Should -Match ([char]0x25B8 + ' 7 s7')
            # Focused on step 1 (index 0): the window biases so step 1 is visible + inverse, and step 7 is not shown.
            $foc = Format-GenAITaskSidebar -Task $task -Selected 0 -Focused $true -Width 20 -Height 8
            $joined = ($foc.Text -join "`n")
            $joined | Should -Match ' 1 s1'
            $joined | Should -Not -Match ([char]0x25B8 + ' 7')
            $inv = @($foc | Where-Object { $_.Inverse })
            $inv.Count | Should -Be 1
            $inv[0].Text | Should -Match ' 1 s1'
        }
    }
}

Describe 'Get-GenAITuiFrame task-panel dispatch' {
    It 'renders the task panel in the sidebar column when SidebarMode is task' {
        InModuleScope PowerGenAI {
            $state = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 90; Height = 24
                NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28
                    Items = @(@{ Name = 'work'; Pinned = $false; Active = $true }) }
                SidebarMode = 'task'
                TaskPanel = @{ Task = @{ Name = 'zzmarker'; Status = 'active'; Done = 0; Total = 1; Steps = @(@{ Num = 1; Desc = 'only'; Status = 'active' }) } }
            }
            $frame = Get-GenAITuiFrame -State $state
            ($frame.Rows -join "`n") | Should -Match 'zzmarker'
            ($frame.Rows -join "`n") | Should -Match 'TASK'
        }
    }
    It 'renders the selected step inverse when the task panel is focused' {
        InModuleScope PowerGenAI {
            $state = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 90; Height = 24
                NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28
                    Items = @(@{ Name = 'work'; Pinned = $false; Active = $true }) }
                SidebarMode = 'task'
                TaskPanel = @{ Focused = $true; Selected = 1
                    Task = @{ Name = 'zz'; Status = 'active'; Done = 0; Total = 2
                        Steps = @(@{ Num = 1; Desc = 'one'; Status = 'active' }, @{ Num = 2; Desc = 'two'; Status = 'pending' }) } }
            }
            $frame = Get-GenAITuiFrame -State $state
            ($frame.Rows -join "`n") | Should -Match ([char]27 + '\[7m')   # ESC[7m inverse for the selected row
        }
    }
}

Describe 'Test-GenAITaskRunArg' {
    It 'is true for run / run all / run 3' {
        InModuleScope PowerGenAI {
            foreach ($a in @('run', 'run all', 'run 3', '  run  ')) { Test-GenAITaskRunArg -Arg $a | Should -BeTrue }
        }
    }
    It 'is false for other subcommands and blanks' {
        InModuleScope PowerGenAI {
            foreach ($a in @('', 'plan', 'show', 'runner', 'list')) { Test-GenAITaskRunArg -Arg $a | Should -BeFalse }
        }
    }
}

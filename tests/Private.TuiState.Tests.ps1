BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAITuiState' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 14
                NewWhileScrolled = 0
                Status = ''
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            for ($i = 1; $i -le 30; $i++) { $script:st.Lines.Add(@{ Text = "line$i"; Color = 'Gray' }) }
            $script:ctx = @{ History = @('old one'); CommandNames = @('help', 'models') }
        }
    }
    It 'scrolls up by page and clamps at the top' {
        InModuleScope PowerGenAI {
            # Height=14 => viewH=7; one page scrolls by 7, clamps at maxOffset = 30 - 7 = 23.
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='ScrollUp'; Amount='Page' } -Context $script:ctx
            $r.State.ScrollOffset | Should -Be 7
            1..20 | ForEach-Object { $r = Update-GenAITuiState -State $r.State -Action @{ Type='ScrollUp'; Amount='Page' } -Context $script:ctx }
            $r.State.ScrollOffset | Should -Be 23
        }
    }
    It 'ScrollBottom pins live and clears the new counter' {
        InModuleScope PowerGenAI {
            $script:st.ScrollOffset = 9; $script:st.NewWhileScrolled = 4
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='ScrollBottom' } -Context $script:ctx
            $r.State.ScrollOffset | Should -Be 0
            $r.State.NewWhileScrolled | Should -Be 0
        }
    }
    It 'SelectStart anchors at the mapped buffer position and drags' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='SelectStart'; Row=0; Col=2 } -Context $script:ctx
            $r.State.Selection.Dragging | Should -BeTrue
            $r.State.Selection.Active | Should -BeTrue
            $r.State.Selection.Anchor.Line | Should -Be 23
            $r.State.Selection.Anchor.Char | Should -Be 2
        }
    }
    It 'SelectExtend moves focus; SelectEnd stops dragging but keeps the selection' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='SelectStart'; Row=0; Col=0 } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectExtend'; Row=2; Col=3; EdgeUp=$false; EdgeDown=$false } -Context $script:ctx
            $r.State.Selection.Focus.Line | Should -Be 25
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectEnd' } -Context $script:ctx
            $r.State.Selection.Dragging | Should -BeFalse
            $r.State.Selection.Active | Should -BeTrue
        }
    }
    It 'CopyOrClear with a selection emits a Copy effect and clears it' {
        InModuleScope PowerGenAI {
            $script:st.Selection = @{ Active=$true; Dragging=$false; Anchor=@{Line=0;Char=0}; Focus=@{Line=0;Char=5} }
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CopyOrClear' } -Context $script:ctx
            @($r.Effects | Where-Object { $_.Type -eq 'Copy' }).Count | Should -Be 1
            @($r.Effects)[0].Text | Should -Be 'line1'
            $r.State.Selection.Active | Should -BeFalse
        }
    }
    It 'CopyOrClear on a zero-width selection copies nothing and does not claim copied' {
        InModuleScope PowerGenAI {
            $script:st.Selection = @{ Active=$true; Dragging=$false; Anchor=@{Line=0;Char=3}; Focus=@{Line=0;Char=3} }
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CopyOrClear' } -Context $script:ctx
            @($r.Effects).Count | Should -Be 0
            $r.State.Status | Should -Not -Be 'copied'
            $r.State.Selection.Active | Should -BeFalse
        }
    }
    It 'CopyOrClear without selection clears the input buffer' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = 'typed stuff'; $script:st.Input.Cursor = 5
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CopyOrClear' } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be ''
            @($r.Effects).Count | Should -Be 0
        }
    }
    It 'EditorKey types into the input via the line editor' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='EditorKey'; Vk=65; Char='a' } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be 'a'
            $r.State.Input.Cursor | Should -Be 1
        }
    }
    It 'Enter emits a SubmitLine effect and resets the input' {
        InModuleScope PowerGenAI {
            $script:st.Input = @{ Buffer = 'hello'; Cursor = 5; HistoryIndex = 1; Tabbed = $false }
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='EditorKey'; Vk=13; Char=[char]13 } -Context $script:ctx
            @($r.Effects)[0].Type | Should -Be 'SubmitLine'
            @($r.Effects)[0].Text | Should -Be 'hello'
            $r.State.Input.Buffer | Should -Be ''
        }
    }
    It 'Resize updates dimensions and clamps the offset' {
        InModuleScope PowerGenAI {
            $script:st.ScrollOffset = 25
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='Resize'; Width=40; Height=40 } -Context $script:ctx
            $r.State.Height | Should -Be 40
            $r.State.ScrollOffset | Should -Be 0
        }
    }
    It 'edge-dragging scrolls while extending' {
        InModuleScope PowerGenAI {
            $script:st.ScrollOffset = 0
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='SelectStart'; Row=0; Col=0 } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectExtend'; Row=-1; Col=0; EdgeUp=$true; EdgeDown=$false } -Context $script:ctx
            $r.State.ScrollOffset | Should -Be 1
        }
    }
    It 'SelectExtend records EdgeDir and LastCol; SelectEnd zeroes EdgeDir' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='SelectStart'; Row=0; Col=0 } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectExtend'; Row=-1; Col=7; EdgeUp=$true; EdgeDown=$false } -Context $script:ctx
            $r.State.Selection.EdgeDir | Should -Be -1
            $r.State.Selection.LastCol | Should -Be 7
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectExtend'; Row=2; Col=9; EdgeUp=$false; EdgeDown=$false } -Context $script:ctx
            $r.State.Selection.EdgeDir | Should -Be 0
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectExtend'; Row=99; Col=4; EdgeUp=$false; EdgeDown=$true } -Context $script:ctx
            $r.State.Selection.EdgeDir | Should -Be 1
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectEnd' } -Context $script:ctx
            $r.State.Selection.EdgeDir | Should -Be 0
        }
    }
    It 'ClearSelection zeroes EdgeDir' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='SelectStart'; Row=0; Col=0 } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='SelectExtend'; Row=-1; Col=2; EdgeUp=$true; EdgeDown=$false } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ClearSelection' } -Context $script:ctx
            $r.State.Selection.EdgeDir | Should -Be 0
        }
    }
}

Describe 'Update-GenAITuiState session panel' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sp = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 100; Height = 24
                NewWhileScrolled = 0; Status = ''
                Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28
                    Items = @(
                        @{ Name = 'a'; Pinned = $false; Active = $false },
                        @{ Name = 'b'; Pinned = $false; Active = $true },
                        @{ Name = 'c'; Pinned = $false; Active = $false }
                    ) }
            }
        }
    }
    It 'focus sets Focused and selects the active item' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'SessionPanelFocus' }
            $r.State.SessionPanel.Focused | Should -BeTrue
            $r.State.SessionPanel.Selected | Should -Be 1
        }
    }
    It 'move clamps within the item bounds' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true; $script:sp.SessionPanel.Selected = 0
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionMove'; Dir=-1 }).State.SessionPanel.Selected | Should -Be 0
            $script:sp.SessionPanel.Selected = 2
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionMove'; Dir=1 }).State.SessionPanel.Selected | Should -Be 2
            $script:sp.SessionPanel.Selected = 0
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionMove'; Dir=1 }).State.SessionPanel.Selected | Should -Be 1
        }
    }
    It 'activate on a non-active pick emits SwitchSession and clears focus' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true; $script:sp.SessionPanel.Selected = 2
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'SessionActivate' }
            $r.State.SessionPanel.Focused | Should -BeFalse
            @($r.Effects | Where-Object { $_.Type -eq 'SwitchSession' }).Count | Should -Be 1
            @($r.Effects | Where-Object { $_.Type -eq 'SwitchSession' })[0].Name | Should -Be 'c'
        }
    }
    It 'activate on the already-active pick emits no effect' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true; $script:sp.SessionPanel.Selected = 1
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'SessionActivate' }
            @($r.Effects | Where-Object { $_.Type -eq 'SwitchSession' }).Count | Should -Be 0
        }
    }
    It 'blur clears focus' {
        InModuleScope PowerGenAI {
            $script:sp.SessionPanel.Focused = $true
            (Update-GenAITuiState -State $script:sp -Action @{ Type='SessionBlur' }).State.SessionPanel.Focused | Should -BeFalse
        }
    }
    It 'ToggleTaskPanel shows the column in task mode and clears session focus' {
        InModuleScope PowerGenAI {
            $script:sp.SidebarMode = 'sessions'
            $script:sp.SessionPanel.Visible = $false
            $script:sp.SessionPanel.Focused = $true
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'ToggleTaskPanel' }
            $r.State.SidebarMode | Should -Be 'task'
            $r.State.SessionPanel.Visible | Should -BeTrue
            $r.State.SessionPanel.Focused | Should -BeFalse
        }
    }
    It 'SessionPanelFocus returns the column to sessions mode' {
        InModuleScope PowerGenAI {
            $script:sp.SidebarMode = 'task'
            $r = Update-GenAITuiState -State $script:sp -Action @{ Type = 'SessionPanelFocus' }
            $r.State.SidebarMode | Should -Be 'sessions'
            $r.State.SessionPanel.Focused | Should -BeTrue
        }
    }
}

Describe 'Update-GenAITuiState task panel' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:tp = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 100; Height = 24
                NewWhileScrolled = 0; Status = ''
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28; Items = @() }
                SidebarMode = 'task'
                TaskPanel = @{
                    Focused = $false; Selected = 0
                    Task = @{ Name = 't'; Status = 'active'; Done = 1; Total = 4
                        Steps = @(
                            @{ Num = 1; Desc = 's0'; Status = 'done' }
                            @{ Num = 2; Desc = 's1'; Status = 'active' }
                            @{ Num = 3; Desc = 's2'; Status = 'pending' }
                            @{ Num = 4; Desc = 's3'; Status = 'pending' }
                        ) }
                }
            }
        }
    }
    It 'focus sets Focused and defaults Selected to the active step' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskPanelFocus' }
            $r.State.TaskPanel.Focused | Should -BeTrue
            $r.State.TaskPanel.Selected | Should -Be 1   # step 2 (index 1) is active
        }
    }
    It 'focus is a no-op when not in task mode' {
        InModuleScope PowerGenAI {
            $script:tp.SidebarMode = 'sessions'
            $r = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskPanelFocus' }
            $r.State.TaskPanel.Focused | Should -BeFalse
        }
    }
    It 'focus is a no-op when the sidebar column is not visible' {
        InModuleScope PowerGenAI {
            $script:tp.SessionPanel.Visible = $false
            $r = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskPanelFocus' }
            $r.State.TaskPanel.Focused | Should -BeFalse
        }
    }
    It 'focus defaults Selected to the first not-done/skipped step when none is active' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Task.Steps = @(
                @{ Num = 1; Desc = 'a'; Status = 'done' }
                @{ Num = 2; Desc = 'b'; Status = 'skipped' }
                @{ Num = 3; Desc = 'c'; Status = 'pending' }
            )
            $r = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskPanelFocus' }
            $r.State.TaskPanel.Selected | Should -Be 2
        }
    }
    It 'move clamps within the step bounds when focused' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Focused = $true; $script:tp.TaskPanel.Selected = 0
            (Update-GenAITuiState -State $script:tp -Action @{ Type='TaskPanelMove'; Dir=-1 }).State.TaskPanel.Selected | Should -Be 0
            $script:tp.TaskPanel.Selected = 3
            (Update-GenAITuiState -State $script:tp -Action @{ Type='TaskPanelMove'; Dir=1 }).State.TaskPanel.Selected | Should -Be 3
            $script:tp.TaskPanel.Selected = 0
            (Update-GenAITuiState -State $script:tp -Action @{ Type='TaskPanelMove'; Dir=1 }).State.TaskPanel.Selected | Should -Be 1
        }
    }
    It 'move is ignored when not focused' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Focused = $false; $script:tp.TaskPanel.Selected = 1
            (Update-GenAITuiState -State $script:tp -Action @{ Type='TaskPanelMove'; Dir=1 }).State.TaskPanel.Selected | Should -Be 1
        }
    }
    It 'blur clears focus' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Focused = $true
            (Update-GenAITuiState -State $script:tp -Action @{ Type='TaskPanelBlur' }).State.TaskPanel.Focused | Should -BeFalse
        }
    }
    It 'Enter emits a TaskRun effect and blurs (selection is informational for run)' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Focused = $true; $script:tp.TaskPanel.Selected = 2
            $r = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskRunKey' }
            @($r.Effects | Where-Object { $_.Type -eq 'TaskRun' }).Count | Should -Be 1
            $r.State.TaskPanel.Focused | Should -BeFalse
        }
    }
    It 'skip emits a TaskStep skip effect for the selected step number and blurs' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Focused = $true; $script:tp.TaskPanel.Selected = 2   # step Num 3
            $r = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskSkipKey' }
            $fx = @($r.Effects | Where-Object { $_.Type -eq 'TaskStep' })
            $fx.Count | Should -Be 1
            $fx[0].Verb | Should -Be 'skip'
            $fx[0].Num | Should -Be 3
            $r.State.TaskPanel.Focused | Should -BeFalse
        }
    }
    It 'reset emits a TaskStep reset effect for the selected step number' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Focused = $true; $script:tp.TaskPanel.Selected = 0   # step Num 1
            $r = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskResetKey' }
            $fx = @($r.Effects | Where-Object { $_.Type -eq 'TaskStep' })
            $fx[0].Verb | Should -Be 'reset'
            $fx[0].Num | Should -Be 1
        }
    }
    It 'run/skip/reset are graceful no-ops (no effect) when there is no task, but still blur' {
        InModuleScope PowerGenAI {
            $script:tp.TaskPanel.Task = $null
            $script:tp.TaskPanel.Focused = $true
            $r1 = Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskRunKey' }
            @($r1.Effects).Count | Should -Be 0
            $r1.State.TaskPanel.Focused | Should -BeFalse
            $script:tp.TaskPanel.Focused = $true
            @((Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskSkipKey' }).Effects).Count | Should -Be 0
            $script:tp.TaskPanel.Focused = $true
            @((Update-GenAITuiState -State $script:tp -Action @{ Type = 'TaskResetKey' }).Effects).Count | Should -Be 0
        }
    }
}

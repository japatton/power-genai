BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Convert-GenAITuiEvent' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Height = 20
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
            }
        }
    }
    It 'maps PgUp/PgDn to page scrolling' {
        InModuleScope PowerGenAI {
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=33; Char=[char]0; Ctrl=$false } -State $script:st).Type | Should -Be 'ScrollUp'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=34; Char=[char]0; Ctrl=$false } -State $script:st).Type | Should -Be 'ScrollDown'
        }
    }
    It 'maps Ctrl+Home/Ctrl+End to top/bottom; plain Home/End stay editor keys' {
        InModuleScope PowerGenAI {
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=36; Char=[char]0; Ctrl=$true } -State $script:st).Type | Should -Be 'ScrollTop'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=35; Char=[char]0; Ctrl=$true } -State $script:st).Type | Should -Be 'ScrollBottom'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=36; Char=[char]0; Ctrl=$false } -State $script:st).Type | Should -Be 'EditorKey'
        }
    }
    It 'maps Ctrl+C to CopyOrClear and ignores key-up events' {
        InModuleScope PowerGenAI {
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=67; Char=[char]3; Ctrl=$true } -State $script:st).Type | Should -Be 'CopyOrClear'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$false; VirtualKey=67; Char=[char]3; Ctrl=$true } -State $script:st).Type | Should -Be 'None'
        }
    }
    It 'maps wheel to 3-line scrolls' {
        InModuleScope PowerGenAI {
            $up = Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=120; MouseX=0; MouseY=0; MouseButton=0; Moved=$false } -State $script:st
            $up.Type | Should -Be 'ScrollUp'; $up.Amount | Should -Be 3
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=-120; MouseX=0; MouseY=0; MouseButton=0; Moved=$false } -State $script:st).Type | Should -Be 'ScrollDown'
        }
    }
    It 'starts selection only inside the viewport (rows 6..H-2)' {
        InModuleScope PowerGenAI {
            # First viewport screen row is 6 (1-based) => MouseY=5 maps to Row 0.
            $a = Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=5; MouseY=5; MouseButton=1; Moved=$false } -State $script:st
            $a.Type | Should -Be 'SelectStart'; $a.Row | Should -Be 0; $a.Col | Should -Be 5
            # MouseY=4 (screen row 5) is still in the header band -> None.
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=5; MouseY=4; MouseButton=1; Moved=$false } -State $script:st).Type | Should -Be 'None'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=5; MouseY=0; MouseButton=1; Moved=$false } -State $script:st).Type | Should -Be 'None'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=5; MouseY=19; MouseButton=1; Moved=$false } -State $script:st).Type | Should -Be 'None'
        }
    }
    It 'extends only while dragging and ends on release' {
        InModuleScope PowerGenAI {
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=5; MouseY=5; MouseButton=1; Moved=$true } -State $script:st).Type | Should -Be 'None'
            $script:st.Selection.Dragging = $true
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=5; MouseY=5; MouseButton=1; Moved=$true } -State $script:st).Type | Should -Be 'SelectExtend'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=5; MouseY=5; MouseButton=0; Moved=$false } -State $script:st).Type | Should -Be 'SelectEnd'
        }
    }
    It 'maps Escape to ClearSelection only when a selection is active' {
        InModuleScope PowerGenAI {
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=27; Char=[char]27; Ctrl=$false } -State $script:st).Type | Should -Be 'EditorKey'
            $script:st.Selection.Active = $true
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=27; Char=[char]27; Ctrl=$false } -State $script:st).Type | Should -Be 'ClearSelection'
        }
    }
    It 'maps resize and passes other keys to the editor' {
        InModuleScope PowerGenAI {
            $r = Convert-GenAITuiEvent -RawEvent @{ Kind='Resize'; Width=100; Height=30 } -State $script:st
            $r.Type | Should -Be 'Resize'; $r.Width | Should -Be 100
            $k = Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=65; Char='a'; Ctrl=$false } -State $script:st
            $k.Type | Should -Be 'EditorKey'; $k.Char | Should -Be 'a'
        }
    }
}

Describe 'TuiNative compile smoke' {
    It 'compiles the embedded C# and exposes the expected members' {
        InModuleScope PowerGenAI {
            Initialize-GenAITuiType | Should -BeTrue
            $t = 'PowerGenAI.TuiNative' -as [type]
            $t | Should -Not -BeNullOrEmpty
            @($t.GetMethod('Initialize'), $t.GetMethod('ReadEvent'), $t.GetMethod('Restore')) | Should -Not -Contain $null
        }
    }
}

Describe 'Convert-GenAITuiEvent session panel' {
    It 'maps Ctrl+S to SessionPanelFocus when the panel is visible and unfocused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'SessionPanelFocus'
        }
    }
    It 'maps Ctrl+S to SessionBlur when already focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $true } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'SessionBlur'
        }
    }
    It 'routes arrows/Enter/Esc to Session actions only when focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $true } }
            $up = Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=38; Char=[char]0; Ctrl=$false } -State $st
            $up.Type | Should -Be 'SessionMove'; $up.Dir | Should -Be -1
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=40; Char=[char]0; Ctrl=$false } -State $st).Dir | Should -Be 1
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=13; Char=[char]13; Ctrl=$false } -State $st).Type | Should -Be 'SessionActivate'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=27; Char=[char]27; Ctrl=$false } -State $st).Type | Should -Be 'SessionBlur'
        }
    }
    It 'swallows other keys while the panel is focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $true } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=65; Char='a'; Ctrl=$false } -State $st).Type | Should -Be 'None'
        }
    }
    It 'leaves keys untouched when no SessionPanel key is present (back-compat)' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char='s'; Ctrl=$true } -State $st).Type | Should -Be 'EditorKey'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=65; Char='a'; Ctrl=$false } -State $st).Type | Should -Be 'EditorKey'
        }
    }
    It 'does not start a selection in the sidebar column and clamps Col to content width' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false; Width = 28 } }
            # content width = 100 - 28 - 1 = 71; a click at x=80 (inside the viewport, MouseY=6) is in the sidebar -> None
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=80; MouseY=6; MouseButton=1; Moved=$false } -State $st).Type | Should -Be 'None'
            # a click at x=10 is in content -> SelectStart with Col preserved
            $a = Convert-GenAITuiEvent -RawEvent @{ Kind='Mouse'; WheelDelta=0; MouseX=10; MouseY=6; MouseButton=1; Moved=$false } -State $st
            $a.Type | Should -Be 'SelectStart'; $a.Col | Should -Be 10
        }
    }
    It 'maps Ctrl+T to ToggleTaskPanel from any state, even while the panel is focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=84; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'ToggleTaskPanel'
            # Placed before the focused-session nav block, so it fires even while the panel owns nav keys.
            $st.SessionPanel.Focused = $true
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=84; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'ToggleTaskPanel'
            # Plain T (no Ctrl) stays an editor key.
            $st.SessionPanel.Focused = $false
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=84; Char='t'; Ctrl=$false } -State $st).Type | Should -Be 'EditorKey'
        }
    }
}

Describe 'Convert-GenAITuiEvent task panel' {
    It 'Ctrl+T cycles: sessions -> task view -> focus -> blur' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false }
                SidebarMode = 'sessions'
                TaskPanel = @{ Focused = $false; Selected = 0 } }
            # Not in task mode -> flip to the task view (today's behavior).
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=84; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'ToggleTaskPanel'
            # Task mode, visible, unfocused -> focus the task panel.
            $st.SidebarMode = 'task'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=84; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'TaskPanelFocus'
            # Focused -> blur.
            $st.TaskPanel.Focused = $true
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=84; Char=[char]0; Ctrl=$true } -State $st).Type | Should -Be 'TaskPanelBlur'
        }
    }
    It 'routes arrows/Enter/Esc/s/r to task actions only when focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false }
                SidebarMode = 'task'
                TaskPanel = @{ Focused = $true; Selected = 0 } }
            $up = Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=38; Char=[char]0; Ctrl=$false } -State $st
            $up.Type | Should -Be 'TaskPanelMove'; $up.Dir | Should -Be -1
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=40; Char=[char]0; Ctrl=$false } -State $st).Dir | Should -Be 1
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=13; Char=[char]13; Ctrl=$false } -State $st).Type | Should -Be 'TaskRunKey'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=27; Char=[char]27; Ctrl=$false } -State $st).Type | Should -Be 'TaskPanelBlur'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char='s'; Ctrl=$false } -State $st).Type | Should -Be 'TaskSkipKey'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char='S'; Ctrl=$false } -State $st).Type | Should -Be 'TaskSkipKey'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=82; Char='r'; Ctrl=$false } -State $st).Type | Should -Be 'TaskResetKey'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=82; Char='R'; Ctrl=$false } -State $st).Type | Should -Be 'TaskResetKey'
        }
    }
    It 'swallows all other keys while the task panel is focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false }
                SidebarMode = 'task'
                TaskPanel = @{ Focused = $true; Selected = 0 } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=65; Char='a'; Ctrl=$false } -State $st).Type | Should -Be 'None'
        }
    }
    It 'leaves task nav keys to the editor when the panel is not focused' {
        InModuleScope PowerGenAI {
            $st = @{ Height = 20; Width = 100
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                SessionPanel = @{ Visible = $true; Focused = $false }
                SidebarMode = 'task'
                TaskPanel = @{ Focused = $false; Selected = 0 } }
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=83; Char='s'; Ctrl=$false } -State $st).Type | Should -Be 'EditorKey'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=38; Char=[char]0; Ctrl=$false } -State $st).Type | Should -Be 'EditorKey'
        }
    }
}

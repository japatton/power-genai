BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiFrame' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 10
                NewWhileScrolled = 0
                Status = ''
                Header = @{ Version = '2.0.0'; Model = 'test-model'; Turns = 0; Tokens = 0 }
            }
        }
    }
    It 'returns exactly Height rows, each padded to visible Width' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows.Count | Should -Be 10
            $esc = [char]27
            foreach ($r in $f.Rows) {
                $plain = $r -replace "$esc\[[0-9;]*m", ''
                $plain.Length | Should -Be 40
            }
        }
    }
    It 'shows the wordmark and model in the header' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows[0] | Should -Match 'PowerGenAI v2\.0\.0'
            $f.Rows[1] | Should -Match 'test-model'
        }
    }
    It 'renders the live tail and LIVE status when not scrolled' {
        InModuleScope PowerGenAI {
            for ($i = 1; $i -le 20; $i++) { $script:st.Lines.Add(@{ Text = "line$i"; Color = 'Gray' }) }
            $f = Get-GenAITuiFrame -State $script:st
            ($f.Rows[3..7] -join '') | Should -Match 'line20'
            $f.Rows[8] | Should -Match 'LIVE'
        }
    }
    It 'windows the scrolled view and reports new-line count' {
        InModuleScope PowerGenAI {
            for ($i = 1; $i -le 20; $i++) { $script:st.Lines.Add(@{ Text = "line$i"; Color = 'Gray' }) }
            $script:st.ScrollOffset = 10
            $script:st.NewWhileScrolled = 3
            $f = Get-GenAITuiFrame -State $script:st
            ($f.Rows[3..7] -join '') | Should -Match 'line10'
            ($f.Rows[3..7] -join '') | Should -Not -Match 'line20'
            $f.Rows[8] | Should -Match '\[3 new\]'
        }
    }
    It 'wraps selection spans in inverse video' {
        InModuleScope PowerGenAI {
            $script:st.Lines.Add(@{ Text = 'select me please'; Color = 'Gray' })
            $script:st.Selection = @{ Active = $true; Dragging = $false; Anchor = @{ Line = 0; Char = 7 }; Focus = @{ Line = 0; Char = 9 } }
            $f = Get-GenAITuiFrame -State $script:st
            $esc = [char]27
            ($f.Rows[3..7] -join '') | Should -Match ([regex]::Escape("$esc[7m") + 'me' + [regex]::Escape("$esc[27m"))
        }
    }
    It 'renders the input row with prompt and reports CursorCol' {
        InModuleScope PowerGenAI {
            $script:st.Input = @{ Buffer = 'hello'; Cursor = 5; HistoryIndex = 0; Tabbed = $false }
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows[9] | Should -Match '> hello'
            $f.CursorCol | Should -Be 8
        }
    }
    It 'h-scrolls a long input so the cursor stays visible' {
        InModuleScope PowerGenAI {
            $script:st.Input = @{ Buffer = ('a' * 60); Cursor = 60; HistoryIndex = 0; Tabbed = $false }
            $f = Get-GenAITuiFrame -State $script:st
            $f.CursorCol | Should -BeLessOrEqual 40
            $f.CursorCol | Should -BeGreaterThan 2
        }
    }
    It 'renders a custom InputPrompt label and adjusts CursorCol' {
        InModuleScope PowerGenAI {
            $script:st.InputPrompt = 'Name: '
            $script:st.Input = @{ Buffer = 'abc'; Cursor = 3; HistoryIndex = 0; Tabbed = $false }
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows[9] | Should -Match 'Name: abc'
            $f.CursorCol | Should -Be 10
        }
    }
    It 'truncates an over-long prompt label leaving at least 10 input columns' {
        InModuleScope PowerGenAI {
            $script:st.InputPrompt = ('q' * 60) + ': '
            $script:st.Input = @{ Buffer = 'x'; Cursor = 1; HistoryIndex = 0; Tabbed = $false }
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows[9] | Should -Match '\.\.\.'
            $f.CursorCol | Should -BeLessOrEqual 40
        }
    }
    It 'defaults to the classic prompt when InputPrompt is absent' {
        InModuleScope PowerGenAI {
            $script:st.Remove('InputPrompt')
            $script:st.Input = @{ Buffer = 'hi'; Cursor = 2; HistoryIndex = 0; Tabbed = $false }
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows[9] | Should -Match '> hi'
            $f.CursorCol | Should -Be 5
        }
    }
    It 'renders STREAM and JSON badges and last-turn timing in the header' {
        InModuleScope PowerGenAI {
            $script:st.Width = 80
            $script:st.Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 3; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = 4.25 }
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows[1] | Should -Match 'STREAM on'
            $f.Rows[1] | Should -Match 'JSON \?'
            $f.Rows[1] | Should -Match 'last 4\.3s'
            $f.Rows[1] | Should -Match 'turns 3'
            $f.Rows[1] | Should -Not -Match 'tokens'
        }
    }
    It 'omits the last-turn segment until measured and renders stream off' {
        InModuleScope PowerGenAI {
            $script:st.Width = 80
            $script:st.Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 12; StreamOn = $false; JsonMode = 'off'; LastTurnSeconds = $null }
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows[1] | Should -Match 'STREAM off'
            $f.Rows[1] | Should -Match 'JSON off'
            $f.Rows[1] | Should -Match 'tokens 12'
            $f.Rows[1] | Should -Not -Match 'last '
        }
    }
    It 'reserves LogoCols in the header rows when set' {
        InModuleScope PowerGenAI {
            $script:st.Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null; LogoCols = 13 }
            $f = Get-GenAITuiFrame -State $script:st
            $esc = [char]27
            foreach ($i in 0..2) {
                $plain = $f.Rows[$i] -replace "$esc\[[0-9;]*m", ''
                $plain.Length | Should -Be 40
                $plain.Substring(0, 13) | Should -Be (' ' * 13)
            }
            # The rule shares the text's 2-space indent: 13 logo cols, then '  ', then dashes -
            # so the separator starts in the same column as the wordmark above it.
            $rule = ($f.Rows[2] -replace "$esc\[[0-9;]*m", '')
            $rule.Substring(13, 2) | Should -Be '  '
            $rule.Substring(15) | Should -Be ('-' * 25)
            $wordmark = ($f.Rows[0] -replace "$esc\[[0-9;]*m", '')
            $wordmark.IndexOf('P') | Should -Be 15   # rule dashes and the wordmark share column 15
        }
    }
    It 'indents the separator to match the header text when no logo is reserved' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:st
            $esc = [char]27
            ($f.Rows[2] -replace "$esc\[[0-9;]*m", '') | Should -Be ('  ' + ('-' * 38))
        }
    }
}

Describe 'Get-GenAITuiFrame vim badge' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false; VimMode = 'Insert' }
                Width = 40; Height = 12
                NewWhileScrolled = 0
                Status = ''
                Header = @{ Version = '2.0.0'; Model = 'test-model'; Turns = 0; Tokens = 0 }
            }
        }
    }
    It 'prefixes the input prompt with [N] in Normal mode' {
        InModuleScope PowerGenAI {
            $script:st.Input.VimMode = 'Normal'
            $script:st.Input.Buffer = 'hi'
            $frame = Get-GenAITuiFrame -State $script:st
            ($frame.Rows -join "`n") | Should -Match '\[N\]'
        }
    }
    It 'prefixes the input prompt with [V] in Visual mode' {
        InModuleScope PowerGenAI {
            $script:st.Input.VimMode = 'Visual'
            $frame = Get-GenAITuiFrame -State $script:st
            ($frame.Rows -join "`n") | Should -Match '\[V\]'
        }
    }
    It 'shows no badge in Insert mode' {
        InModuleScope PowerGenAI {
            $script:st.Input.VimMode = 'Insert'
            $frame = Get-GenAITuiFrame -State $script:st
            ($frame.Rows -join "`n") | Should -Not -Match '\[N\]'
        }
    }
}

Describe 'Get-GenAITuiFrame segmented rows' {
    It 'renders a segmented line with multiple colors and keeps Height rows' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $st.Lines.Add(@{ Text = 'hi code'; Color = 'Gray'; Segments = @(@{ Text='hi '; Color='Gray' }, @{ Text='code'; Color='Cyan' }) })
            $f = Get-GenAITuiFrame -State $st
            $f.Rows.Count | Should -Be 10
            $e = [char]27
            ($f.Rows -join "`n") | Should -Match "$e\[96mcode"
        }
    }
}

Describe 'Get-GenAITuiFrame theming' {
    It 'uses a custom State.ColorMap to recolor a role token' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
                ColorMap = @{ heading = '38;2;1;2;3'; Gray = '37' }
            }
            $st.Lines.Add(@{ Text = 'Hi'; Color = 'heading' })
            $f = Get-GenAITuiFrame -State $st
            $e = [char]27
            ($f.Rows -join "`n") | Should -Match "$e\[38;2;1;2;3m"
        }
    }
    It 'still renders literal color names when no ColorMap is present (back-compat)' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $st.Lines.Add(@{ Text = 'x'; Color = 'Cyan' })
            $f = Get-GenAITuiFrame -State $st
            $e = [char]27
            ($f.Rows -join "`n") | Should -Match "$e\[96m"
        }
    }
}

Describe 'Get-GenAITuiFrame session sidebar' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sf = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 80; Height = 12
                NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28
                    Items = @(@{ Name = 'work'; Pinned = $false; Active = $true }) }
            }
        }
    }
    It 'keeps exactly Height rows each padded to Width with the sidebar shown' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:sf
            $f.Rows.Count | Should -Be 12
            $esc = [char]27
            foreach ($r in $f.Rows) { ($r -replace "$esc\[[0-9;]*m", '').Length | Should -Be 80 }
        }
    }
    It 'renders the SESSIONS title and the session name in the viewport band' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:sf
            ($f.Rows[3..9] -join "`n") | Should -Match 'SESSIONS'
            ($f.Rows[3..9] -join "`n") | Should -Match 'work'
        }
    }
    It 'draws a separator column between content and sidebar' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:sf
            ($f.Rows[3..9] -join "`n") | Should -Match ([char]0x2502)
        }
    }
    It 'auto-hides the sidebar below 50 columns' {
        InModuleScope PowerGenAI {
            $script:sf.Width = 48
            $f = Get-GenAITuiFrame -State $script:sf
            ($f.Rows[3..9] -join "`n") | Should -Not -Match 'SESSIONS'
        }
    }
    It 'is byte-identical to today when the panel is hidden' {
        InModuleScope PowerGenAI {
            for ($i = 1; $i -le 6; $i++) { $script:sf.Lines.Add(@{ Text = "line$i"; Color = 'Gray' }) }
            $withHidden = $script:sf.Clone()
            $withHidden.SessionPanel = @{ Visible = $false; Focused = $false; Selected = 0; Width = 28; Items = @() }
            $a = Get-GenAITuiFrame -State $withHidden
            $noPanel = $script:sf.Clone(); $noPanel.Remove('SessionPanel')
            $b = Get-GenAITuiFrame -State $noPanel
            ($a.Rows -join "`n") | Should -Be ($b.Rows -join "`n")
        }
    }
}

Describe 'Get-GenAITuiFrame battery span' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:bf = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 80; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = '87%'; BatteryRole = 'glyph-ok' }
                ColorMap = @{ 'header-title' = '96'; 'header-meta' = '90'; 'glyph-ok' = '92'; 'separator' = '90'; 'Gray' = '37'; 'status' = '90'; 'input' = '37' }
            }
        }
    }
    It 'renders the battery text in the header row' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:bf
            ($f.Rows[1] -replace ([char]27 + '\[[0-9;]*m'), '') | Should -Match '87%'
        }
    }
    It 'colors the battery span with its level role' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:bf
            $e = [char]27
            $f.Rows[1] | Should -Match ([regex]::Escape("$e[92m") + '87%')
        }
    }
    It 'keeps Height rows and full Width when the battery is shown' {
        InModuleScope PowerGenAI {
            $f = Get-GenAITuiFrame -State $script:bf
            $f.Rows.Count | Should -Be 10
            $e = [char]27
            ($f.Rows[1] -replace "$e\[[0-9;]*m", '').Length | Should -Be 80
        }
    }
    It 'drops the battery (keeps the model) when the header is too narrow' {
        InModuleScope PowerGenAI {
            $script:bf.Width = 30
            $f = Get-GenAITuiFrame -State $script:bf
            $plain = $f.Rows[1] -replace ([char]27 + '\[[0-9;]*m'), ''
            $plain | Should -Match 'Model'
            $plain | Should -Not -Match '87%'
        }
    }
    It 'is byte-identical in the header row whether BatteryText is empty or absent' {
        InModuleScope PowerGenAI {
            $script:bf.Header.BatteryText = ''
            $a = Get-GenAITuiFrame -State $script:bf
            $script:bf.Header.Remove('BatteryText'); $script:bf.Header.Remove('BatteryRole')
            $b = Get-GenAITuiFrame -State $script:bf
            $a.Rows[1] | Should -Be $b.Rows[1]
        }
    }
}

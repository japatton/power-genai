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
}

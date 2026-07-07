BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiInputLayout' {
    It 'lays a short input on one row with the cursor after the prompt' {
        InModuleScope PowerGenAI {
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer 'hi' -Cursor 2 -Width 40   # innerW 36
            $l.TotalRows | Should -Be 1
            @($l.Rows).Count | Should -Be 1
            $l.Rows[0] | Should -Be '> hi'
            $l.CursorRow | Should -Be 0
            $l.CursorCol | Should -Be 4
        }
    }
    It 'wraps across rows character-based and places the cursor by div/mod' {
        InModuleScope PowerGenAI {
            # innerW = 10 - prompt '> ' (2) + 18 chars = 20 composed -> 3 rows (20+1 over 10)
            $buf = 'abcdefghijklmnopqr'
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor 18 -Width 14
            $l.TotalRows | Should -Be 3
            $l.Rows[0] | Should -Be '> abcdefgh'
            $l.Rows[1] | Should -Be 'ijklmnopqr'
            $l.CursorRow | Should -Be 2      # composed idx 20 -> row 2
            $l.CursorCol | Should -Be 0
        }
    }
    It 'caps shown rows at five and windows to keep the cursor visible (tail preferred)' {
        InModuleScope PowerGenAI {
            $buf = ('x' * 100)                                # innerW 10 -> 11 total rows
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor 100 -Width 14
            $l.TotalRows | Should -Be 11
            @($l.Rows).Count | Should -Be 5
            $l.CursorRow | Should -Be 4                       # cursor on the last shown row
            $l.Rows[4].Length | Should -BeLessOrEqual 10
            # cursor at the START edits the head: window slides so row 0 is shown
            $l2 = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor 0 -Width 14
            $l2.CursorRow | Should -Be 0
            $l2.Rows[0] | Should -Be '> xxxxxxxx'
        }
    }
}
Describe 'Get-GenAITuiPromptLabel' {
    It 'defaults to "> " and adds no prefix in Insert mode' {
        InModuleScope PowerGenAI {
            $s = @{ Input = @{ Buffer = ''; Cursor = 0; VimMode = 'Insert' } }
            Get-GenAITuiPromptLabel -State $s -Width 40 | Should -Be '> '
        }
    }
    It 'truncates an over-long prompt to Width-10 with an ellipsis suffix, THEN prefixes the vim badge' {
        InModuleScope PowerGenAI {
            # truncate-then-prefix must match the frame's historical order exactly:
            # maxLabel = 40-10 = 30 -> Substring(0,27) + '...' -> then '[N] ' on top (final length 34).
            $s = @{ InputPrompt = ('q' * 60) + ': '; Input = @{ Buffer = ''; Cursor = 0; VimMode = 'Normal' } }
            $l = Get-GenAITuiPromptLabel -State $s -Width 40
            $l | Should -Be ('[N] ' + ('q' * 27) + '...')
            $l.Length | Should -Be 34
        }
    }
    It 'prefixes [V] in Visual mode without truncating a short prompt' {
        InModuleScope PowerGenAI {
            $s = @{ InputPrompt = 'Name: '; Input = @{ Buffer = ''; Cursor = 0; VimMode = 'Visual' } }
            Get-GenAITuiPromptLabel -State $s -Width 40 | Should -Be '[V] Name: '
        }
    }
}
Describe 'Get-GenAITuiBottomLayout' {
    It 'degrades to the classic layout on small terminals' {
        InModuleScope PowerGenAI {
            $s = @{ Height = 12; Width = 90; Input = @{ Buffer = ''; Cursor = 0; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $false } }
            $b = Get-GenAITuiBottomLayout -State $s
            $b.Boxed | Should -BeFalse
            $b.StatusRowIdx | Should -Be 11                    # H-1, exactly today
            $b.ViewH | Should -Be (12 - (Get-GenAITuiHeaderHeight) - 2)
        }
    }
    It 'computes the boxed geometry and grows with wrapped input' {
        InModuleScope PowerGenAI {
            $hh = Get-GenAITuiHeaderHeight
            $s = @{ Height = 30; Width = 90; Input = @{ Buffer = 'hi'; Cursor = 2; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $false } }
            $b = Get-GenAITuiBottomLayout -State $s
            $b.Boxed | Should -BeTrue
            $b.InteriorRows | Should -Be 1
            $b.ViewH | Should -Be (30 - $hh - 1 - 4)
            $b.StatusRowIdx | Should -Be ($hh + $b.ViewH + 1)
            $b.BoxTopIdx | Should -Be ($b.StatusRowIdx + 1)
            $b.FooterRowIdx | Should -Be 30
            $s.Input.Buffer = ('y' * 200); $s.Input.Cursor = 200   # innerW 86 -> 3 rows
            (Get-GenAITuiBottomLayout -State $s).InteriorRows | Should -Be 3
        }
    }
    It 'forces one interior row during reverse-search' {
        InModuleScope PowerGenAI {
            $s = @{ Height = 30; Width = 90; Input = @{ Buffer = ('y' * 200); Cursor = 200; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $true } }
            (Get-GenAITuiBottomLayout -State $s).InteriorRows | Should -Be 1
        }
    }
    It 'Get-GenAITuiStatusRow returns the layout status row' {
        InModuleScope PowerGenAI {
            $s = @{ Height = 12; Width = 90; Input = @{ Buffer = ''; Cursor = 0; VimMode = '' }; InputPrompt = '> '; ReverseSearch = @{ Active = $false } }
            Get-GenAITuiStatusRow -State $s | Should -Be 11
        }
    }
}

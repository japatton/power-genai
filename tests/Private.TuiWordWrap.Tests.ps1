BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiVisualRowsForLine word wrapping' {
    It 'breaks at the last space instead of mid-word' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'alpha beta gamma'; Color = 'text' } -LineIndex 0 -Width 12)
            $rows.Count | Should -Be 2
            $rows[0].Text | Should -Be 'alpha beta'    # break at the space before gamma
            $rows[1].Text | Should -Be 'gamma'
            $rows[0].CharStart | Should -Be 0
            $rows[0].Length | Should -Be 10
            $rows[1].CharStart | Should -Be 11          # the break space is consumed
            $rows[1].Length | Should -Be 5
        }
    }
    It 'a word ending exactly at the width fills the row and consumes the following space' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'abcde xyz'; Color = 'text' } -LineIndex 0 -Width 5)
            $rows[0].Text | Should -Be 'abcde'
            $rows[1].Text | Should -Be 'xyz'
            $rows[1].CharStart | Should -Be 6
        }
    }
    It 'hard-breaks an unbreakable token longer than the width' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = ('x' * 25); Color = 'text' } -LineIndex 0 -Width 10)
            $rows.Count | Should -Be 3
            $rows[0].Text | Should -Be ('x' * 10)
            $rows[2].Text | Should -Be ('x' * 5)
            $rows[1].CharStart | Should -Be 10           # contiguous mapping when hard-breaking
        }
    }
    It 'text that fits is emitted whole, trailing spaces included' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'short  '; Color = 'text' } -LineIndex 0 -Width 20)
            $rows.Count | Should -Be 1
            $rows[0].Text | Should -Be 'short  '
        }
    }
    It 'empty text still emits one empty row' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = ''; Color = 'text' } -LineIndex 3 -Width 10)
            $rows.Count | Should -Be 1
            $rows[0].Length | Should -Be 0
        }
    }
    It 'slices segment runs to the word-boundary rows preserving roles' {
        InModuleScope PowerGenAI {
            $line = @{ Text = 'bold text plus more'; Color = 'text'; Segments = @(
                @{ Text = 'bold text'; Color = 'heading' }, @{ Text = ' plus more'; Color = 'text' }) }
            $rows = @(Get-GenAITuiVisualRowsForLine -Line $line -LineIndex 0 -Width 14)
            $rows.Count | Should -Be 2
            $rows[0].Text | Should -Be 'bold text plus'
            $rows[1].Text | Should -Be 'more'
            # row 0 spans both runs; the second run's slice keeps its own role
            @($rows[0].Segments).Count | Should -Be 2
            @($rows[0].Segments)[0].Color | Should -Be 'heading'
            @($rows[1].Segments)[0].Text | Should -Be 'more'
        }
    }
    It 'a lone leading space with no later break hard-breaks (no empty visual rows)' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = (' ' + ('y' * 20)); Color = 'text' } -LineIndex 0 -Width 8)
            foreach ($r in $rows) { [int]$r.Length | Should -BeGreaterThan 0 }
            ($rows | ForEach-Object { $_.Text }) -join '' | Should -Be (' ' + ('y' * 20))
        }
    }
}
Describe 'Add-GenAITuiLine scrolled-up anchor bump' {
    It 'bumps ScrollOffset by the REAL wrapped row count at the content width' {
        InModuleScope PowerGenAI {
            # Width 50 with a visible 28-col sidebar -> content width 21 (50 - 28 - 1); the
            # sidebar only splits at Width >= 50, so the fixture must be at least that wide.
            $state = @{
                Width = 50; Height = 24; Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 5; NewWhileScrolled = 0; LinesVersion = 0; VisCache = $null
                Selection = @{ Active = $false; Dragging = $false }
                SessionPanel = @{ Visible = $true; Width = 28 }
            }
            # 'aaaa bbbb cccc dddd eeee' (24 chars) at content width 21: word wrap -> 2 rows
            # ('aaaa bbbb cccc dddd' + 'eeee'); the old estimate ceiling(24/50) said 1.
            Add-GenAITuiLine -State $state -Text 'aaaa bbbb cccc dddd eeee' -Color 'text'
            $state.ScrollOffset | Should -Be 7
        }
    }
}

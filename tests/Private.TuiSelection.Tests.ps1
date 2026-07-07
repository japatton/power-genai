BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiSelectionText' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:s = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                Selection = @{ Active = $true; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
            }
            $script:s.Lines.Add(@{ Text = 'first line'; Color = 'Gray' })
            $script:s.Lines.Add(@{ Text = 'second'; Color = 'Gray' })
            $script:s.Lines.Add(@{ Text = 'third line here'; Color = 'Gray' })
        }
    }
    It 'extracts a same-line span' {
        InModuleScope PowerGenAI {
            $script:s.Selection.Anchor = @{ Line = 0; Char = 6 }
            $script:s.Selection.Focus  = @{ Line = 0; Char = 10 }
            Get-GenAITuiSelectionText -State $script:s | Should -Be 'line'
        }
    }
    It 'extracts a multi-line span joined with newlines' {
        InModuleScope PowerGenAI {
            $script:s.Selection.Anchor = @{ Line = 0; Char = 6 }
            $script:s.Selection.Focus  = @{ Line = 2; Char = 5 }
            Get-GenAITuiSelectionText -State $script:s | Should -Be ("line`nsecond`nthird")
        }
    }
    It 'normalizes a reversed (upward) drag' {
        InModuleScope PowerGenAI {
            $script:s.Selection.Anchor = @{ Line = 2; Char = 5 }
            $script:s.Selection.Focus  = @{ Line = 0; Char = 6 }
            Get-GenAITuiSelectionText -State $script:s | Should -Be ("line`nsecond`nthird")
        }
    }
    It 'returns empty when no selection is active' {
        InModuleScope PowerGenAI {
            $script:s.Selection.Active = $false
            Get-GenAITuiSelectionText -State $script:s | Should -Be ''
        }
    }
}

Describe 'Add-GenAITuiLine' {
    It 'appends a line and leaves a live view pinned' {
        InModuleScope PowerGenAI {
            $s = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0; NewWhileScrolled = 0; Width = 10; Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} } }
            Add-GenAITuiLine -State $s -Text 'hello' -Color 'Gray'
            $s.Lines.Count | Should -Be 1
            $s.ScrollOffset | Should -Be 0
            $s.NewWhileScrolled | Should -Be 0
        }
    }
    It 'keeps a scrolled view stable and counts new lines (wrap-aware)' {
        InModuleScope PowerGenAI {
            $s = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 4; NewWhileScrolled = 0; Width = 10; Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} } }
            # The bump counts REAL wrapped rows at the content width. Get-GenAITuiContentWidth floors
            # width at 20 (Max(20, Width)), so 25 x's hard-break into 2 rows (20 + 5), not 3; +2 -> 6.
            Add-GenAITuiLine -State $s -Text ('x' * 25) -Color 'Gray'
            $s.ScrollOffset | Should -Be 6
            $s.NewWhileScrolled | Should -Be 1
        }
    }
    It 'trims at the cap and shifts selection line indexes' {
        InModuleScope PowerGenAI {
            $s = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0; NewWhileScrolled = 0; Width = 80; Selection = @{ Active = $true; Dragging = $false; Anchor = @{ Line = 4990; Char = 0 }; Focus = @{ Line = 4991; Char = 2 } } }
            for ($i = 0; $i -lt 5000; $i++) { $s.Lines.Add(@{ Text = "l$i"; Color = 'Gray' }) }
            Add-GenAITuiLine -State $s -Text 'overflow' -Color 'Gray'
            $s.Lines.Count | Should -Be 5000
            $s.Lines[0].Text | Should -Be 'l1'
            $s.Selection.Anchor.Line | Should -Be 4989
        }
    }
    It 'clears a selection trimmed out of existence' {
        InModuleScope PowerGenAI {
            $s = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0; NewWhileScrolled = 0; Width = 80; Selection = @{ Active = $true; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 2 } } }
            for ($i = 0; $i -lt 5000; $i++) { $s.Lines.Add(@{ Text = "l$i"; Color = 'Gray' }) }
            Add-GenAITuiLine -State $s -Text 'overflow' -Color 'Gray'
            $s.Selection.Active | Should -BeFalse
        }
    }
}

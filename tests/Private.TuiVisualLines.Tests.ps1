BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAITuiVisualLine' {
    It 'returns one row per short line and preserves color + identity' {
        InModuleScope PowerGenAI {
            $lines = [System.Collections.Generic.List[hashtable]]::new()
            $lines.Add(@{ Text = 'alpha'; Color = 'Gray' })
            $lines.Add(@{ Text = 'beta'; Color = 'Cyan' })
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 10)
            $rows.Count | Should -Be 2
            $rows[0].LineIndex | Should -Be 0
            $rows[1].Color | Should -Be 'Cyan'
            $rows[1].CharStart | Should -Be 0
        }
    }
    It 'hard-wraps long lines into width-sized rows with correct offsets' {
        InModuleScope PowerGenAI {
            $lines = [System.Collections.Generic.List[hashtable]]::new()
            $lines.Add(@{ Text = ('x' * 25); Color = 'Gray' })
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 10)
            $rows.Count | Should -Be 3
            $rows[1].CharStart | Should -Be 10
            $rows[2].Length | Should -Be 5
            ($rows | ForEach-Object { $_.LineIndex } | Select-Object -Unique) | Should -Be 0
        }
    }
    It 'keeps an exact-width line as a single row' {
        InModuleScope PowerGenAI {
            $lines = [System.Collections.Generic.List[hashtable]]::new()
            $lines.Add(@{ Text = ('y' * 10); Color = 'Gray' })
            @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 10).Count | Should -Be 1
        }
    }
    It 'represents an empty logical line as one empty row' {
        InModuleScope PowerGenAI {
            $lines = [System.Collections.Generic.List[hashtable]]::new()
            $lines.Add(@{ Text = ''; Color = 'Gray' })
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 10)
            $rows.Count | Should -Be 1
            $rows[0].Length | Should -Be 0
        }
    }
    It 'returns empty for an empty buffer' {
        InModuleScope PowerGenAI {
            $lines = [System.Collections.Generic.List[hashtable]]::new()
            @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 10).Count | Should -Be 0
        }
    }
}

Describe 'ConvertTo-GenAITuiVisualLine segments' {
    It 'slices segments per visual row preserving the plain-text invariant' {
        InModuleScope PowerGenAI {
            $segs = @(@{ Text = 'abcd'; Color = 'Cyan' }, @{ Text = 'efgh'; Color = 'Gray' })
            $lines = @(@{ Text = 'abcdefgh'; Color = 'Gray'; Segments = $segs })
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 5)
            $rows.Count | Should -Be 2
            (($rows[0].Segments | ForEach-Object Text) -join '') | Should -Be $rows[0].Text   # 'abcde'
            (($rows[1].Segments | ForEach-Object Text) -join '') | Should -Be $rows[1].Text   # 'fgh'
            $rows[0].Text | Should -Be 'abcde'
            $rows[1].Text | Should -Be 'fgh'
        }
    }
    It 'leaves rows from a no-Segments line without a Segments field (back-compat)' {
        InModuleScope PowerGenAI {
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines @(@{ Text = 'hello'; Color = 'Gray' }) -Width 80)
            $rows[0].ContainsKey('Segments') | Should -BeFalse
        }
    }
}

Describe 'Get-GenAITuiVisualRowsForLine' {
    It 'wraps a multi-row line with the given LineIndex' {
        InModuleScope PowerGenAI {
            $rows = @(Get-GenAITuiVisualRowsForLine -Line @{ Text = 'abcdef'; Color = 'Gray' } -LineIndex 7 -Width 4)
            $rows.Count | Should -Be 2
            $rows[0].LineIndex | Should -Be 7
            $rows[0].Text | Should -Be 'abcd'
            $rows[1].Text | Should -Be 'ef'
            $rows[1].CharStart | Should -Be 4
        }
    }
    It 'matches ConvertTo-GenAITuiVisualLine for a segmented line' {
        InModuleScope PowerGenAI {
            $line = @{ Text = 'hi there'; Color = 'text'; Segments = @(@{ Text = 'hi '; Color = 'text' }, @{ Text = 'there'; Color = 'bold' }) }
            $viaHelper = @(Get-GenAITuiVisualRowsForLine -Line $line -LineIndex 0 -Width 5)
            $viaFull = @(ConvertTo-GenAITuiVisualLine -Lines ([System.Collections.Generic.List[hashtable]]@($line)) -Width 5)
            ($viaHelper | ConvertTo-Json -Depth 6) | Should -Be ($viaFull | ConvertTo-Json -Depth 6)
        }
    }
}

Describe 'ConvertTo-GenAITuiBufferPosition' {
    It 'maps a visual row+column back to logical line+char across wraps' {
        InModuleScope PowerGenAI {
            $lines = [System.Collections.Generic.List[hashtable]]::new()
            $lines.Add(@{ Text = ('x' * 25); Color = 'Gray' })
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 10)
            $p = ConvertTo-GenAITuiBufferPosition -VisualRows $rows -RowIndex 1 -Column 3
            $p.Line | Should -Be 0
            $p.Char | Should -Be 13
        }
    }
    It 'clamps column to the row length and row to the buffer' {
        InModuleScope PowerGenAI {
            $lines = [System.Collections.Generic.List[hashtable]]::new()
            $lines.Add(@{ Text = 'abc'; Color = 'Gray' })
            $rows = @(ConvertTo-GenAITuiVisualLine -Lines $lines -Width 10)
            (ConvertTo-GenAITuiBufferPosition -VisualRows $rows -RowIndex 0 -Column 99).Char | Should -Be 3
            (ConvertTo-GenAITuiBufferPosition -VisualRows $rows -RowIndex 99 -Column 0).Line | Should -Be 0
        }
    }
    It 'returns origin for an empty buffer' {
        InModuleScope PowerGenAI {
            $p = ConvertTo-GenAITuiBufferPosition -VisualRows @() -RowIndex 5 -Column 5
            $p.Line | Should -Be 0
            $p.Char | Should -Be 0
        }
    }
}

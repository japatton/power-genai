function ConvertTo-GenAITuiVisualLine {
    <#
    .SYNOPSIS
        Wraps the TUI conversation buffer into width-sized visual rows (the wrap map).
    .DESCRIPTION
        Pure. Each logical line (@{ Text; Color }) becomes one or more visual rows
        @{ LineIndex; CharStart; Length; Text; Color } via hard wrapping at -Width. The map is
        the single source of truth for BOTH rendering (window slicing) and mouse selection
        (screen cell -> buffer position), so the two can never disagree.
    .PARAMETER Lines
        The conversation buffer (list of @{ Text; Color }).
    .PARAMETER Width
        Viewport width in columns.
    .EXAMPLE
        $rows = @(ConvertTo-GenAITuiVisualLine -Lines $state.Lines -Width $state.Width)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $Lines,
        [int]$Width
    )

    $rows = [System.Collections.Generic.List[hashtable]]::new()
    if (-not $Lines -or $Width -lt 1) { return $rows.ToArray() }

    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $text = [string]$Lines[$i].Text
        $color = [string]$Lines[$i].Color
        if ($text.Length -eq 0) {
            $rows.Add(@{ LineIndex = $i; CharStart = 0; Length = 0; Text = ''; Color = $color })
            continue
        }
        $pos = 0
        while ($pos -lt $text.Length) {
            $len = [Math]::Min($Width, $text.Length - $pos)
            $rows.Add(@{ LineIndex = $i; CharStart = $pos; Length = $len; Text = $text.Substring($pos, $len); Color = $color })
            $pos += $len
        }
    }
    return $rows.ToArray()
}

function ConvertTo-GenAITuiBufferPosition {
    <#
    .SYNOPSIS
        Maps a visual (row, column) back to a logical buffer position (line, char).
    .DESCRIPTION
        Pure inverse of the wrap map: given the visual rows from ConvertTo-GenAITuiVisualLine,
        an absolute visual row index, and a column, returns @{ Line; Char } clamped to valid
        positions (column may equal the row length: an end-of-selection position).
    .PARAMETER VisualRows
        The rows array from ConvertTo-GenAITuiVisualLine.
    .PARAMETER RowIndex
        Absolute visual row index (clamped into range).
    .PARAMETER Column
        Column within the row (clamped to 0..Length).
    .EXAMPLE
        $pos = ConvertTo-GenAITuiBufferPosition -VisualRows $rows -RowIndex 7 -Column 12
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $VisualRows,
        [int]$RowIndex,
        [int]$Column
    )

    $rowsArr = @($VisualRows)
    if ($rowsArr.Count -eq 0) { return @{ Line = 0; Char = 0 } }
    $r = [Math]::Max(0, [Math]::Min($RowIndex, $rowsArr.Count - 1))
    $row = $rowsArr[$r]
    $c = [Math]::Max(0, [Math]::Min($Column, [int]$row.Length))
    return @{ Line = [int]$row.LineIndex; Char = ([int]$row.CharStart + $c) }
}

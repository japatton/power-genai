function Get-GenAITuiVisualRowsForLine {
    <# .SYNOPSIS Wrap ONE logical line (@{ Text; Color; Segments? }) into its visual rows at -Width.
       .DESCRIPTION Pure. The single source of truth for wrapping one line; used by the full wrap
       (ConvertTo-GenAITuiVisualLine) and the incremental cache extension so both produce identical rows.
       .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Line, [Parameter(Mandatory = $true)][int]$LineIndex, [Parameter(Mandatory = $true)][int]$Width)
    $rows = [System.Collections.Generic.List[hashtable]]::new()
    if ($Width -lt 1) { return $rows.ToArray() }
    $text = [string]$Line.Text
    $color = [string]$Line.Color
    $segs = $Line.Segments
    $sliceSegs = {
        param($start, $len)
        $acc = [System.Collections.Generic.List[hashtable]]::new()
        $end = $start + $len
        $cur = 0
        foreach ($s in @($segs)) {
            $sText = [string]$s.Text; $sLen = $sText.Length
            $sStart = $cur; $sEnd = $cur + $sLen; $cur = $sEnd
            if ($sEnd -le $start -or $sStart -ge $end) { continue }
            $from = [Math]::Max($start, $sStart) - $sStart
            $to = [Math]::Min($end, $sEnd) - $sStart
            $acc.Add(@{ Text = $sText.Substring($from, $to - $from); Color = [string]$s.Color })
        }
        $acc.ToArray()
    }
    if ($text.Length -eq 0) {
        $row = @{ LineIndex = $LineIndex; CharStart = 0; Length = 0; Text = ''; Color = $color }
        if ($segs) { $row.Segments = @() }
        $rows.Add($row)
        return $rows.ToArray()
    }
    $pos = 0
    while ($pos -lt $text.Length) {
        $remaining = $text.Length - $pos
        if ($remaining -le $Width) {
            $len = $remaining
            $consume = $len
        } else {
            # Word boundary: break at the LAST space within the Width+1 window (a space at index
            # Width means a word ends exactly at the width). The break space is consumed, not
            # rendered - the next row's CharStart skips it, which selection mapping tolerates
            # because extraction works on logical positions. No space (or only a leading one):
            # hard-break the unbreakable token at Width, exactly as before.
            $window = $text.Substring($pos, $Width + 1)
            $break = $window.LastIndexOf(' ')
            if ($break -le 0) {
                $len = $Width
                $consume = $Width
            } else {
                $len = $break
                $consume = $break + 1
            }
        }
        $row = @{ LineIndex = $LineIndex; CharStart = $pos; Length = $len; Text = $text.Substring($pos, $len); Color = $color }
        if ($segs) { $row.Segments = & $sliceSegs $pos $len }
        $rows.Add($row)
        $pos += $consume
    }
    return $rows.ToArray()
}

function Get-GenAITuiVisualLines {
    <# .SYNOPSIS Cache-aware buffer wrap: reuse State.VisCache when (LinesVersion, Width) match, else
       recompute the full wrap and store it. Returns a [List[hashtable]] (callers wrap in @() as today).
       .NOTES PowerShell 7.6+. Private (not exported). Memoizes onto State.VisCache; output equals a
       fresh ConvertTo-GenAITuiVisualLine. #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State, [Parameter(Mandatory = $true)][int]$Width)
    $cache = $State.VisCache
    if ($cache -and [int]$cache.Version -eq [int]$State.LinesVersion -and [int]$cache.Width -eq $Width) {
        return , $cache.Rows
    }
    $list = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($r in (ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $Width)) { $list.Add($r) }
    $State.VisCache = @{ Version = [int]$State.LinesVersion; Width = $Width; Rows = $list }
    return , $list
}

function ConvertTo-GenAITuiVisualLine {
    <#
    .SYNOPSIS
        Wraps the TUI conversation buffer into width-sized visual rows (the wrap map).
    .DESCRIPTION
        Pure. Each logical line (@{ Text; Color }) becomes one or more visual rows
        @{ LineIndex; CharStart; Length; Text; Color } via hard wrapping at -Width (delegating each
        line to Get-GenAITuiVisualRowsForLine). The map is the single source of truth for BOTH rendering
        (window slicing) and mouse selection (screen cell -> buffer position), so the two can never disagree.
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
        foreach ($r in (Get-GenAITuiVisualRowsForLine -Line $Lines[$i] -LineIndex $i -Width $Width)) { $rows.Add($r) }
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

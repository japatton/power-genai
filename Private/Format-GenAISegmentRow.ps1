function Format-GenAISegmentRow {
    <#
    .SYNOPSIS
        Renders a list of colored segments into a fixed-width ANSI row, with optional selection.
    .DESCRIPTION
        Pure. Builds an exactly-Width visible-character ANSI string: each column takes its color from
        the segment covering it (space padding beyond the text uses Gray), and columns in the
        half-open [SelStart, SelEnd) range (row-local plain offsets) are rendered in inverse video.
        Adjacent columns with the same (color, selected) state are coalesced into one escape run. The
        string ends with a reset. Color codes come from ColorMap (name -> SGR int).
    .PARAMETER Segments
        The row's segments (@{ Text; Color }).
    .PARAMETER Width
        Exact visible width of the output.
    .PARAMETER ColorMap
        Hashtable mapping color name -> SGR code (e.g. Gray=37).
    .PARAMETER SelStart
        Inclusive start of the selected range (row-local). -1/absent disables selection.
    .PARAMETER SelEnd
        Exclusive end of the selected range (row-local).
    .EXAMPLE
        Format-GenAISegmentRow -Segments $segs -Width 80 -ColorMap $cm
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([object[]]$Segments = @(), [int]$Width = 0, [hashtable]$ColorMap = @{}, [int]$SelStart = -1, [int]$SelEnd = -1)

    $e = [char]27
    $chars = [System.Collections.Generic.List[char]]::new()
    $cols = [System.Collections.Generic.List[string]]::new()
    foreach ($s in @($Segments)) {
        $t = [string]$s.Text; $col = [string]$s.Color
        foreach ($ch in $t.ToCharArray()) { if ($chars.Count -ge $Width) { break }; $chars.Add($ch); $cols.Add($col) }
        if ($chars.Count -ge $Width) { break }
    }
    while ($chars.Count -lt $Width) { $chars.Add(' '); $cols.Add('Gray') }

    $sb = [System.Text.StringBuilder]::new()
    $i = 0
    while ($i -lt $Width) {
        $color = $cols[$i]
        $sel = ($SelStart -ge 0 -and $i -ge $SelStart -and $i -lt $SelEnd)
        $j = $i + 1
        while ($j -lt $Width -and $cols[$j] -eq $color -and (($SelStart -ge 0 -and $j -ge $SelStart -and $j -lt $SelEnd) -eq $sel)) { $j++ }
        $code = $ColorMap[$color]; if (-not $code) { $code = 37 }
        [void]$sb.Append("$e[" + $code + 'm')
        if ($sel) { [void]$sb.Append("$e[7m") }
        for ($k = $i; $k -lt $j; $k++) { [void]$sb.Append($chars[$k]) }
        if ($sel) { [void]$sb.Append("$e[27m") }
        $i = $j
    }
    [void]$sb.Append("$e[0m")
    return $sb.ToString()
}

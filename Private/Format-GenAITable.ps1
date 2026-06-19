function Format-GenAITable {
    <#
    .SYNOPSIS
        Renders a markdown pipe-table block into bordered, width-fit segment-lines.
    .DESCRIPTION
        Pure. Takes the raw lines of a table block (header row, delimiter row, body rows), splits
        cells, fits column widths to -Width (ellipsis-truncating overflow, min 3 cols), and emits one
        segment-line per output row (top border, header, separator, body, bottom). Borders use the
        'table-border' role token; the header row uses the 'table-header' role token; body cells keep
        their inline-span colors (Get-GenAIInlineSegment -BaseRole 'text'). Role tokens are resolved by
        the frame colorMap (which also passes literal color names through), so default rendering is
        unchanged while tables become theme-aware. -Ascii uses + - | borders; -Mono drops cell colors.
        Each returned line's Text is the plain concatenation of its Segments.
    .PARAMETER Rows
        Raw markdown lines of the table block.
    .PARAMETER Width
        Target maximum visible width.
    .PARAMETER Ascii
        Use ASCII borders instead of Unicode box-drawing.
    .PARAMETER Mono
        Render all text in Gray (no per-cell color).
    .EXAMPLE
        Format-GenAITable -Rows $block -Width 80
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string[]]$Rows = @(), [int]$Width = 80, [switch]$Ascii, [switch]$Mono)

    $bColor = 'table-border'
    $g = if ($Ascii) {
        @{ TL='+'; TM='+'; TR='+'; ML='+'; MM='+'; MR='+'; BL='+'; BM='+'; BR='+'; H='-'; V='|' }
    } else {
        @{ TL=[char]0x250C; TM=[char]0x252C; TR=[char]0x2510; ML=[char]0x251C; MM=[char]0x253C; MR=[char]0x2524; BL=[char]0x2514; BM=[char]0x2534; BR=[char]0x2518; H=[char]0x2500; V=[char]0x2502 }
    }

    $splitCells = {
        param($line)
        $s = ([string]$line).Trim()
        if ($s.StartsWith('|')) { $s = $s.Substring(1) }
        if ($s.EndsWith('|')) { $s = $s.Substring(0, [Math]::Max(0, $s.Length - 1)) }
        @($s -split '\|' | ForEach-Object { $_.Trim() })
    }
    $plainOf = { param($t) ((@(Get-GenAIInlineSegment -Line ([string]$t) -BaseRole 'text') | ForEach-Object Text) -join '') }

    # Split into header + body, dropping the delimiter row.
    $headerCells = $null; $body = @()
    foreach ($r in $Rows) {
        if ((Test-GenAITableRow -Line $r) -eq 'Delimiter') { continue }
        $cells = & $splitCells $r
        if ($null -eq $headerCells) { $headerCells = $cells } else { $body += , $cells }
    }
    if ($null -eq $headerCells) { return @() }

    $colCount = $headerCells.Count
    foreach ($d in $body) { if ($d.Count -gt $colCount) { $colCount = $d.Count } }
    $padCells = { param($c) $o = @(); for ($i = 0; $i -lt $colCount; $i++) { $o += ($i -lt $c.Count ? [string]$c[$i] : '') }; , $o }
    $header = & $padCells $headerCells
    $bodyRows = @($body | ForEach-Object { & $padCells $_ })

    # Natural widths from display (marker-stripped) text.
    $widths = @(); for ($i = 0; $i -lt $colCount; $i++) { $widths += 0 }
    foreach ($row in (@(, $header) + $bodyRows)) {
        for ($i = 0; $i -lt $colCount; $i++) { $len = (& $plainOf $row[$i]).Length; if ($len -gt $widths[$i]) { $widths[$i] = $len } }
    }
    # Fit to width: overhead = borders+padding = 3*colCount + 1.
    $avail = [Math]::Max($colCount * 3, $Width - (3 * $colCount + 1))
    $sum = ($widths | Measure-Object -Sum).Sum
    if ($sum -gt $avail) {
        for ($i = 0; $i -lt $colCount; $i++) { $widths[$i] = [Math]::Max(3, [int][Math]::Floor($avail * $widths[$i] / [Math]::Max(1, $sum))) }
        # Second pass: if min-width floor-ups caused overflow, shave the widest columns.
        $excess = ($widths | Measure-Object -Sum).Sum - $avail
        while ($excess -gt 0) {
            $maxW = ($widths | Measure-Object -Maximum).Maximum
            for ($i = 0; $i -lt $colCount -and $excess -gt 0; $i++) {
                if ($widths[$i] -eq $maxW -and $widths[$i] -gt 3) { $widths[$i]--; $excess-- }
            }
        }
    }

    # Cell -> segments of exactly width w (padded), preserving color when it fits; truncate to plain.
    $cellSegs = {
        param($txt, $w, $forceColor)
        $plain = & $plainOf $txt
        if ($plain.Length -gt $w) {
            $trunc = if ($w -le 1) { $plain.Substring(0, $w) } else { $plain.Substring(0, $w - 1) + [char]0x2026 }
            return @(@{ Text = $trunc; Color = ($forceColor ?? 'text') })
        }
        $segs = if ($Mono) {
            @(@{ Text = $plain; Color = 'Gray' })
        } elseif ($forceColor) {
            @(@{ Text = $plain; Color = $forceColor })
        } else {
            @(Get-GenAIInlineSegment -Line ([string]$txt) -BaseRole 'text')
        }
        $padLen = $w - $plain.Length
        if ($padLen -gt 0) { $segs = @($segs) + @{ Text = (' ' * $padLen); Color = $bColor } }
        return @($segs)
    }

    $mkBorder = { param($l, $m, $r) $segText = [string]$l; for ($i = 0; $i -lt $colCount; $i++) { $segText += ([string]$g.H * ($widths[$i] + 2)); if ($i -lt $colCount - 1) { $segText += [string]$m } }; $segText += [string]$r; @{ Text = $segText; Color = $bColor; Segments = @(@{ Text = $segText; Color = $bColor }) } }
    $mkRow = {
        param($cells, $forceColor)
        $segs = [System.Collections.Generic.List[hashtable]]::new()
        $segs.Add(@{ Text = [string]$g.V; Color = $bColor })
        for ($i = 0; $i -lt $colCount; $i++) {
            $segs.Add(@{ Text = ' '; Color = $bColor })
            foreach ($cs in (& $cellSegs $cells[$i] $widths[$i] $forceColor)) { $segs.Add($cs) }
            $segs.Add(@{ Text = ' '; Color = $bColor })
            $segs.Add(@{ Text = [string]$g.V; Color = $bColor })
        }
        $plain = ($segs | ForEach-Object Text) -join ''
        @{ Text = $plain; Color = $bColor; Segments = $segs.ToArray() }
    }

    $out = [System.Collections.Generic.List[hashtable]]::new()
    $out.Add((& $mkBorder $g.TL $g.TM $g.TR))
    $out.Add((& $mkRow $header ($Mono ? 'text' : 'table-header')))
    $out.Add((& $mkBorder $g.ML $g.MM $g.MR))
    foreach ($r in $bodyRows) { $out.Add((& $mkRow $r $null)) }
    $out.Add((& $mkBorder $g.BL $g.BM $g.BR))
    return $out.ToArray()
}

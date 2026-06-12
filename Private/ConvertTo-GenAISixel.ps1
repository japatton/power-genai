function ConvertTo-GenAISixel {
    <#
    .SYNOPSIS
        Encodes a character-grid bitmap into a sixel (DCS) graphics string. Pure PowerShell, no dependencies.
    .DESCRIPTION
        Bitmap rows use one character per pixel; '.' (or any character absent from the palette)
        is transparent. Palette maps a character to @(r,g,b) 0-255 (encoded 0-100 per the sixel
        spec). Scale expands each cell to Scale x Scale pixels. Output: ESC P0;1;0q (P2=1 keeps
        unset pixels at the terminal background), raster attributes, palette registers, 6-row
        bands per color with run-length encoding ('$' between colors, '-' between bands),
        ESC \ terminator.
    .PARAMETER Bitmap
        The pixel rows (equal lengths).
    .PARAMETER Palette
        Char -> @(r,g,b) map. Color indexes are assigned in sorted-key order (deterministic).
    .PARAMETER Scale
        Pixel multiplier per cell (default 1).
    .EXAMPLE
        $six = ConvertTo-GenAISixel -Bitmap @('RC','.R') -Palette @{ R=@(255,0,0); C=@(0,255,0) } -Scale 4
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string[]]$Bitmap,
        [Parameter(Mandatory = $true)][hashtable]$Palette,
        [int]$Scale = 1
    )

    $e = [char]27
    $rows = [System.Collections.Generic.List[string]]::new()
    foreach ($srcRow in $Bitmap) {
        $sb = [System.Text.StringBuilder]::new()
        foreach ($ch in $srcRow.ToCharArray()) { [void]$sb.Append([string]$ch * $Scale) }
        $line = $sb.ToString()
        for ($i = 0; $i -lt $Scale; $i++) { $rows.Add($line) }
    }
    $W = $rows[0].Length
    $H = $rows.Count

    $out = [System.Text.StringBuilder]::new()
    [void]$out.Append("$e" + 'P0;1;0q')
    [void]$out.Append('"1;1;' + $W + ';' + $H)

    $colorChars = @($Palette.Keys | Sort-Object)
    for ($c = 0; $c -lt $colorChars.Count; $c++) {
        $rgb = $Palette[[string]$colorChars[$c]]
        $r = [int][Math]::Round([double]$rgb[0] * 100 / 255)
        $g = [int][Math]::Round([double]$rgb[1] * 100 / 255)
        $b = [int][Math]::Round([double]$rgb[2] * 100 / 255)
        [void]$out.Append('#' + $c + ';2;' + $r + ';' + $g + ';' + $b)
    }

    $bandCount = [int][Math]::Ceiling($H / 6.0)
    for ($band = 0; $band -lt $bandCount; $band++) {
        $bandParts = [System.Collections.Generic.List[string]]::new()
        for ($c = 0; $c -lt $colorChars.Count; $c++) {
            $colorChar = [char]([string]$colorChars[$c])
            $data = [System.Text.StringBuilder]::new()
            $any = $false
            $runChar = $null
            $runLen = 0
            for ($x = 0; $x -lt $W; $x++) {
                $mask = 0
                for ($i = 0; $i -lt 6; $i++) {
                    $y = $band * 6 + $i
                    if ($y -lt $H -and $rows[$y][$x] -eq $colorChar) { $mask = $mask -bor (1 -shl $i) }
                }
                if ($mask -gt 0) { $any = $true }
                $sx = [char](63 + $mask)
                if ($null -ne $runChar -and $sx -eq $runChar) { $runLen++ }
                else {
                    if ($null -ne $runChar) {
                        if ($runLen -gt 3) { [void]$data.Append('!' + $runLen + $runChar) }
                        else { [void]$data.Append([string]$runChar * $runLen) }
                    }
                    $runChar = $sx
                    $runLen = 1
                }
            }
            if ($null -ne $runChar) {
                if ($runLen -gt 3) { [void]$data.Append('!' + $runLen + $runChar) }
                else { [void]$data.Append([string]$runChar * $runLen) }
            }
            if ($any) { $bandParts.Add('#' + $c + $data.ToString()) }
        }
        [void]$out.Append(($bandParts -join '$'))
        if ($band -lt ($bandCount - 1)) { [void]$out.Append('-') }
    }
    [void]$out.Append("$e" + '\')
    return $out.ToString()
}

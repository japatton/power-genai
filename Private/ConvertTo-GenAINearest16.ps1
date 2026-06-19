function ConvertTo-GenAINearest16 {
    <#
    .SYNOPSIS
        Returns the ConsoleColor (name + 4-bit SGR) nearest to an RGB triple.
    .DESCRIPTION
        Pure. Squared-RGB-distance nearest match against Get-GenAIConsoleColorTable. Used to degrade
        truecolor theme colors to the 16-color palette (non-truecolor terminals and Write-Host paths).
    .PARAMETER Rgb
        @(r,g,b), each 0-255.
    .EXAMPLE
        ConvertTo-GenAINearest16 -Rgb @(10,250,250)   # -> @{ Name='Cyan'; Sgr=96 }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([int[]]$Rgb = @(0,0,0))
    $r = [int]$Rgb[0]; $g = [int]$Rgb[1]; $b = [int]$Rgb[2]
    $best = $null; $bestD = [double]::MaxValue
    foreach ($c in Get-GenAIConsoleColorTable) {
        $dr = $r - [int]$c.Rgb[0]; $dg = $g - [int]$c.Rgb[1]; $db = $b - [int]$c.Rgb[2]
        $d = ($dr * $dr) + ($dg * $dg) + ($db * $db)
        if ($d -lt $bestD) { $bestD = $d; $best = $c }
    }
    @{ Name = [string]$best.Name; Sgr = [int]$best.Sgr }
}

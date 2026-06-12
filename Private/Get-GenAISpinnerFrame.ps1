function Get-GenAISpinnerFrame {
    <#
    .SYNOPSIS
        Returns one frame of the braille thinking spinner (10-frame cycle).
    .DESCRIPTION
        Pure. Frames are built from codepoints so this file stays ASCII. Index wraps modulo 10
        (negative-safe).
    .PARAMETER Index
        Frame index (any integer).
    .EXAMPLE
        Get-GenAISpinnerFrame -Index 3
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([int]$Index = 0)

    $codepoints = @(0x280B, 0x2819, 0x2839, 0x2838, 0x283C, 0x2834, 0x2826, 0x2827, 0x2807, 0x280F)
    $i = (($Index % 10) + 10) % 10
    return [string][char]$codepoints[$i]
}

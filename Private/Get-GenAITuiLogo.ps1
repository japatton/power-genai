$script:GenAITuiLogoBitmap = @(
    '.....CC..........CC.....'
    '......R..........R......'
    '..RRRRRRRRRRRRRRRRRRRR..'
    '..RR................RR..'
    '..RR................RR..'
    '..RR.GGGGG....GGGGG.RR..'
    'RRRR.GCCCG....GCCCG.RRRR'
    'RRRR.GCCCG....GCCCG.RRRR'
    'RRRR.GGGGG....GGGGG.RRRR'
    '..RR................RR..'
    '..RR................RR..'
    '..RR.RR..RR..RR..RR.RR..'
    '..RR................RR..'
    '..RRRRRRRRRRRRRRRRRRRR..'
)
$script:GenAITuiLogoPalette = @{
    R = @(212, 59, 180)   # chassis -> magenta (wordmark gradient-to)
    C = @(59, 194, 212)   # LEDs    -> cyan    (wordmark gradient-from)
    G = @(136, 127, 196)  # eyes    -> cyan/magenta blend
}

function Get-GenAITuiLogo {
    <#
    .SYNOPSIS
        Returns the PowerGenAI robot mascot as a cached sixel string plus its reserved column width.
    .DESCRIPTION
        The canonical v5 pixel-art bitmap (24x14, three colors: chassis magenta, LED cyan, eye-glow
        cyan/magenta blend) lives here as source literals - no asset file. Encoded once per session via
        ConvertTo-GenAISixel at Scale 4 (96x56 px, the full-size logo) and cached
        in $script:genAITuiLogoSixel. Cols (13) is the content-area column reservation (~96 px / ~8 px
        cells), now that the inner box is gone.
    .EXAMPLE
        $logo = Get-GenAITuiLogo
    .NOTES
        PowerShell 7.6+. Private (not exported). The bitmap is the spec's canonical v5 grid.
    #>
    [CmdletBinding()]
    param()

    if (-not $script:genAITuiLogoSixel) {
        # Scale 4 (96x56 px, ~3 text rows) - the full-size logo, now that the inner box is gone.
        $script:genAITuiLogoSixel = ConvertTo-GenAISixel -Bitmap $script:GenAITuiLogoBitmap -Palette $script:GenAITuiLogoPalette -Scale 4
    }
    return @{ Sixel = $script:genAITuiLogoSixel; Cols = 13 }
}

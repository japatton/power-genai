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
    R = @(226, 75, 74)
    C = @(59, 194, 212)
    G = @(30, 107, 120)
}

function Get-GenAITuiLogo {
    <#
    .SYNOPSIS
        Returns the PowerGenAI robot mascot as a cached sixel string plus its reserved column width.
    .DESCRIPTION
        The canonical v5 pixel-art bitmap (24x14, three colors: chassis red, LED cyan, eye-glow
        teal) lives here as source literals - no asset file. Encoded once per session via
        ConvertTo-GenAISixel at Scale 3 (72x42 px, fits the panel's 2-row inner logo box) and cached
        in $script:genAITuiLogoSixel. Cols (11) is the inner-box column reservation (~72 px / ~8 px
        cells + box borders).
    .EXAMPLE
        $logo = Get-GenAITuiLogo
    .NOTES
        PowerShell 7.6+. Private (not exported). The bitmap is the spec's canonical v5 grid.
    #>
    [CmdletBinding()]
    param()

    if (-not $script:genAITuiLogoSixel) {
        # Scale 3 (72x42 px) fits the panel's 2-row inner logo box (down from the old 3-row Scale 4).
        $script:genAITuiLogoSixel = ConvertTo-GenAISixel -Bitmap $script:GenAITuiLogoBitmap -Palette $script:GenAITuiLogoPalette -Scale 3
    }
    return @{ Sixel = $script:genAITuiLogoSixel; Cols = 11 }
}

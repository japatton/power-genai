function Get-GenAILineColor {
    <#
    .SYNOPSIS
        Returns the console color for one line of markdown-ish AI text, tracking code-block state.
    .DESCRIPTION
        The per-line coloring decision shared by Format-AIResponse (buffered output) and the streaming
        renderer. A code-fence line toggles the code block (the fence line itself is DarkGray); lines
        inside a code block are Cyan; '#' headings are Yellow; lines containing bold (asterisks) are
        White; everything else is Gray. Returns @{ Color = <name>; InCodeBlock = <bool> }, where
        InCodeBlock is the state AFTER this line. Pure.
    .PARAMETER Line
        The line of text to classify.
    .PARAMETER InCodeBlock
        Whether the previous line left us inside a fenced code block.
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Line, [bool]$InCodeBlock)

    $tick3 = [string]([char]96) * 3
    if ($Line.StartsWith($tick3)) {
        return @{ Color = 'DarkGray'; InCodeBlock = (-not $InCodeBlock) }
    }
    if ($InCodeBlock) { return @{ Color = 'Cyan'; InCodeBlock = $true } }
    if ($Line.StartsWith('#')) { return @{ Color = 'Yellow'; InCodeBlock = $false } }

    $star = [char]42; $slash = [char]92
    $boldRegex = "$slash$star$slash$star.*?$slash$star$slash$star"
    if ($Line -match $boldRegex) { return @{ Color = 'White'; InCodeBlock = $false } }

    return @{ Color = 'Gray'; InCodeBlock = $false }
}

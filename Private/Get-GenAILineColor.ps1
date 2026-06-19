function Get-GenAILineColor {
    <#
    .SYNOPSIS
        Returns the semantic role token for one line of markdown-ish AI text, tracking code-block state.
    .DESCRIPTION
        The per-line coloring decision shared by Format-AIResponse (buffered output) and the streaming
        renderer. Returns a semantic role token (NOT a ConsoleColor name) that downstream renderers
        resolve to a color via the theme colorMap. A code-fence line toggles the code block (the fence
        line itself is the 'fence' role); lines inside a code block are 'code'; '#' headings are
        'heading'; lines containing bold (asterisks) are 'bold'; everything else is 'text'. Returns
        @{ Color = <role>; InCodeBlock = <bool> }, where InCodeBlock is the state AFTER this line. Pure.
    .PARAMETER Line
        The line of text to classify.
    .PARAMETER InCodeBlock
        Whether the previous line left us inside a fenced code block.
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Line, [bool]$InCodeBlock)

    $tick3 = [string]([char]96) * 3
    if ($Line.StartsWith($tick3)) {
        return @{ Color = 'fence'; InCodeBlock = (-not $InCodeBlock) }
    }
    if ($InCodeBlock) { return @{ Color = 'code'; InCodeBlock = $true } }
    if ($Line.StartsWith('#')) { return @{ Color = 'heading'; InCodeBlock = $false } }

    $star = [char]42; $slash = [char]92
    $boldRegex = "$slash$star$slash$star.*?$slash$star$slash$star"
    if ($Line -match $boldRegex) { return @{ Color = 'bold'; InCodeBlock = $false } }

    return @{ Color = 'text'; InCodeBlock = $false }
}

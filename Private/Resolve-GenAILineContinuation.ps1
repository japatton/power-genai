function Resolve-GenAILineContinuation {
    <#
    .SYNOPSIS
        Decides whether a submitted input line continues onto the next (trailing backslash).
    .DESCRIPTION
        Pure helper for the multi-line input feature. A physical line ending in a single backslash
        signals "continue on the next line"; the backslash is stripped and Read-GenAILine keeps
        reading, joining lines with a newline. Returns @{ Continues = <bool>; Text = <line without the
        trailing continuation backslash> }.
    .PARAMETER Line
        One physical input line.
    .EXAMPLE
        $r = Resolve-GenAILineContinuation -Line 'first part\'   # -> Continues=$true, Text='first part'
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param([AllowEmptyString()][AllowNull()][string]$Line)

    if ($null -eq $Line) { return @{ Continues = $false; Text = '' } }
    if ($Line.EndsWith('\')) { return @{ Continues = $true; Text = $Line.Substring(0, $Line.Length - 1) } }
    return @{ Continues = $false; Text = $Line }
}

function Test-GenAITableRow {
    <#
    .SYNOPSIS
        Classifies a line for the markdown-table state machine: Pipe, Delimiter, or None.
    .DESCRIPTION
        Pure. A Delimiter row is the markdown header rule (cells of dashes with optional colons,
        e.g. |---|:--:|). A Pipe row is any other line containing a '|'. Everything else is None.
        A table block begins where a Pipe row is immediately followed by a Delimiter row.
    .PARAMETER Line
        The line to classify.
    .EXAMPLE
        Test-GenAITableRow -Line '| a | b |'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Line = '')
    $t = ([string]$Line).Trim()
    if ($t -eq '') { return 'None' }
    if ($t -match '^\|?\s*:?-{1,}:?\s*(\|\s*:?-{1,}:?\s*)*\|?$') { return 'Delimiter' }
    if ($t.Contains('|')) { return 'Pipe' }
    return 'None'
}

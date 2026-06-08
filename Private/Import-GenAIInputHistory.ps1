function Import-GenAIInputHistory {
    <#
    .SYNOPSIS
        Loads persisted REPL input history (the last Max non-empty lines) from a file.
    .DESCRIPTION
        Returns the most recent Max non-blank lines from the history file as a string array (oldest
        first), or an empty array if the file does not exist. Always returns an array. Pure read.
    .PARAMETER Path
        Path to the history file (see Get-GenAIHistoryPath).
    .PARAMETER Max
        Maximum number of most-recent entries to return (default 500).
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Path, [int]$Max = 500)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) { return @() }

    $lines = @(Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    if ($lines.Count -gt $Max) { $lines = $lines[($lines.Count - $Max)..($lines.Count - 1)] }
    # Return the lines; callers wrap in @(...) so a single entry is still treated as a list.
    return $lines
}

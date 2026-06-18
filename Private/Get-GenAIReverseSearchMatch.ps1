function Get-GenAIReverseSearchMatch {
    <#
    .SYNOPSIS
        Finds the index of the next input-history entry matching a reverse-search query.
    .DESCRIPTION
        Pure helper for the Ctrl+R reverse incremental search. Scans History from StartIndex in
        Direction (default -1 = toward older entries) and returns the index of the first entry that
        contains Query as a case-insensitive substring, or -1 if none. An empty Query matches the
        entry at the (clamped) StartIndex - so opening the search highlights the most recent entry.
    .PARAMETER History
        The input history, oldest first (newest at the highest index).
    .PARAMETER Query
        The substring to search for (case-insensitive). Empty returns the StartIndex entry.
    .PARAMETER StartIndex
        Where to begin scanning. < 0 or out of range clamps to the newest entry (Count - 1).
    .PARAMETER Direction
        -1 to scan toward older entries (default), +1 toward newer.
    .EXAMPLE
        Get-GenAIReverseSearchMatch -History $h -Query 'git' -StartIndex ($h.Count - 1)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [string[]]$History = @(),
        [string]$Query = '',
        [int]$StartIndex = -1,
        [int]$Direction = -1
    )

    $h = @($History)
    if ($h.Count -eq 0) { return -1 }
    $dir = if ($Direction -ge 0) { 1 } else { -1 }
    $start = if ($StartIndex -lt 0 -or $StartIndex -ge $h.Count) { $h.Count - 1 } else { $StartIndex }

    if ([string]::IsNullOrEmpty($Query)) {
        if ($start -ge 0 -and $start -lt $h.Count) { return $start }
        return -1
    }

    for ($i = $start; $i -ge 0 -and $i -lt $h.Count; $i += $dir) {
        if (([string]$h[$i]).IndexOf($Query, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $i }
    }
    return -1
}

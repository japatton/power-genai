function Get-GenAITuiRowDiff {
    <#
    .SYNOPSIS
        Diffs two TUI frames row-by-row, returning only the rows that must be rewritten.
    .DESCRIPTION
        Pure. When the frames have the same height, returns @{ Row; Text } for each changed
        row (0-based). When the heights differ (resize, first frame), every current row is
        returned so the writer repaints the whole screen.
    .PARAMETER Previous
        The previously rendered frame rows (string[]).
    .PARAMETER Current
        The new frame rows (string[]).
    .EXAMPLE
        $diffs = @(Get-GenAITuiRowDiff -Previous $prev -Current $frame.Rows)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [string[]]$Previous = @(),
        [string[]]$Current = @()
    )

    $out = [System.Collections.Generic.List[hashtable]]::new()
    if ($Previous.Count -ne $Current.Count) {
        for ($i = 0; $i -lt $Current.Count; $i++) { $out.Add(@{ Row = $i; Text = $Current[$i] }) }
        return $out.ToArray()
    }
    for ($i = 0; $i -lt $Current.Count; $i++) {
        if ($Current[$i] -cne $Previous[$i]) { $out.Add(@{ Row = $i; Text = $Current[$i] }) }
    }
    return $out.ToArray()
}

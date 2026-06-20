# Private/Get-GenAITuiContentWidth.ps1
function Get-GenAITuiContentWidth {
    <#
    .SYNOPSIS
        Returns the viewport content width, reserving columns for the session sidebar when shown.
    .DESCRIPTION
        Pure. The conversation content uses the full terminal width unless the session sidebar is
        visible and the terminal is at least 50 columns wide, in which case it reserves the panel
        width plus one separator column. Both Get-GenAITuiFrame and Update-GenAITuiState call this so
        the wrap map (rendering) and selection mapping always agree on the same content width.
    .PARAMETER State
        The TUI state hashtable (reads Width and optional SessionPanel).
    .EXAMPLE
        $cw = Get-GenAITuiContentWidth -State $state
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)

    $W = [Math]::Max(20, [int]$State.Width)
    $sp = $State.SessionPanel
    if ($sp -and [bool]$sp.Visible -and $W -ge 50) {
        $pw = [int]$sp.Width
        if ($pw -gt 0) { return $W - $pw - 1 }   # a non-positive width means no panel column -> no split
    }
    return $W
}

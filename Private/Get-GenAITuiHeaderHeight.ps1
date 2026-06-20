# Private/Get-GenAITuiHeaderHeight.ps1
function Get-GenAITuiHeaderHeight {
    <#
    .SYNOPSIS
        The TUI header's fixed row count (the framed panel).
    .DESCRIPTION
        Pure constant. The header is a 6-row framed panel; the frame emits this many header rows and
        the viewport/event/reducer geometry all derive from it (viewport height = H - height - 2;
        first viewport screen row = height + 1). Centralized so the layout has one source of truth.
    .EXAMPLE
        $hh = Get-GenAITuiHeaderHeight   # 6
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param()
    return 6
}

function Add-GenAITuiPanelBackground {
    <#
    .SYNOPSIS
        Wraps an already-colored TUI row so a background SGR persists across the whole row.
    .DESCRIPTION
        Pure. Given a composed row (foreground ANSI segments separated by ESC[0m resets) and a
        background SGR substring (e.g. '48;2;14;59;59' or '40'), returns the row with the background set
        at the start and re-asserted after every ESC[0m (which would otherwise clear it), then a final
        ESC[0m. Foreground sequences are left untouched, so the row's text colors are unchanged. An
        empty BgCode returns the row unchanged (the no-tint regression path).
    .PARAMETER Row
        The composed, foreground-colored row string.
    .PARAMETER BgCode
        The background SGR substring (between ESC[ and m). Empty -> no change.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Row = '', [string]$BgCode = '')
    if ([string]::IsNullOrEmpty($BgCode)) { return $Row }
    $e = [char]27
    $open = "$e[" + $BgCode + 'm'
    $reset = "$e[0m"
    return $open + ($Row -replace [regex]::Escape($reset), ($reset + $open)) + $reset
}

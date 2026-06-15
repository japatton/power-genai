function Show-GenAITuiLogo {
    <#
    .SYNOPSIS
        Re-emits the cached sixel mascot at the top-left of the TUI header (when a logo region is reserved).
    .DESCRIPTION
        The robot is drawn as pixels that get cleared whenever the cells under it are repainted.
        Both the main loop (after a header-changing render) and Write-GenAIOutput (after streaming
        a line during an uncaptured command) call this so the mascot persists through redraws.
        No-op when no logo region is reserved (Header.LogoCols 0/absent) or the state is missing.
    .EXAMPLE
        Show-GenAITuiLogo
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (writes a sixel to the console).
    #>
    [CmdletBinding()]
    param()
    if ($script:genAITuiState -and $script:genAITuiState.Header -and [int]$script:genAITuiState.Header.LogoCols -gt 0) {
        $logo = Get-GenAITuiLogo
        try { [Console]::Write([char]27 + '[1;1H' + $logo.Sixel) } catch { Write-Verbose 'sixel emit failed' }
    }
}

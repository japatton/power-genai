function Show-GenAITuiLogo {
    <#
    .SYNOPSIS
        Re-emits the cached sixel mascot inside the framed header's inner logo box (when a logo region is reserved).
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
        # No inner box now: the logo floats in the content area. Top-left of content = screen row 2,
        # column 3 (outer border col1, gutter col2, first content cell col3). The ~3-row logo spans rows 2-4.
        try { [Console]::Write([char]27 + '[2;3H' + $logo.Sixel) } catch { Write-Verbose 'sixel emit failed' }
    }
}

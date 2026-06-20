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
        # The inner logo box top border is panel row 2, so the logo content begins at screen row 3,
        # column 4 (outer pipe col1, gutter col2, inner pipe col3, first content cell col4).
        try { [Console]::Write([char]27 + '[3;4H' + $logo.Sixel) } catch { Write-Verbose 'sixel emit failed' }
    }
}

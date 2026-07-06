function Write-GenAIOutput {
    <#
    .SYNOPSIS
        Emits a line of command output to whichever surface is live: the TUI buffer or the console.
    .DESCRIPTION
        The dual-mode output primitive for interactive commands that must render progressively
        AND run uncaptured under the TUI alt-screen (e.g. /buildfeature). When the TUI is active
        (and its state is published) each newline-split line is appended via Add-GenAITuiLine and
        the frame is re-rendered once. Otherwise - classic mode, non-TUI hosts, and tests - it is
        plain Write-Host, so existing behavior and test mocks are unchanged.
    .PARAMETER Text
        The text to emit (may contain newlines; split into lines).
    .PARAMETER Color
        ConsoleColor name (default Gray).
    .EXAMPLE
        Write-GenAIOutput -Text "`n- Saved." -Color 'Green'
    .NOTES
        PowerShell 7.6+. Private (not exported). The TUI render branch is the thin/untested layer;
        the classic branch and the per-line append are covered.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Text = '',
        [string]$Color = 'Gray'
    )

    $lines = ($Text -replace "`r`n", "`n") -split "`n"
    if ($script:genAITuiActive -and $script:genAITuiState) {
        foreach ($ln in $lines) { Add-GenAITuiLine -State $script:genAITuiState -Text $ln -Color $Color }
        if ([string]$script:genAITuiState.SidebarMode -eq 'task') { $script:genAITuiState.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
        $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State $script:genAITuiState)
        Show-GenAITuiLogo
    } else {
        foreach ($ln in $lines) { Write-Host -Object $ln -ForegroundColor $Color }
    }
}

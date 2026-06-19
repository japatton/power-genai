function Set-GenAITheme {
    <#
    .SYNOPSIS
        Lists themes, or switches the active color theme (the /theme command).
    .DESCRIPTION
        With no argument, lists available themes (the active one marked) and the current theme. With a
        name, switches: sets $script:genAIActiveTheme (resolved), and when the TUI is live recomputes
        $script:genAITuiState.ColorMap from the theme + truecolor capability and requests a repaint.
        An unknown name prints a warning and changes nothing.
    .PARAMETER CommandInput
        A theme name, or empty to list.
    .EXAMPLE
        Set-GenAITheme -CommandInput 'nord'
    .NOTES
        PowerShell 7.6+. Registered as the /theme slash command. Startup theme: $POWERGENAI_THEME.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets the in-memory active theme; no system state changes.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $reg = if ($script:GenAIThemes) { $script:GenAIThemes } else { Get-GenAIThemeRegistry }
    $arg = ([string]$CommandInput).Trim()
    $current = if ($script:genAIActiveTheme) { [string]$script:genAIActiveTheme.Name } else { 'default' }

    if ([string]::IsNullOrWhiteSpace($arg)) {
        Write-Host "`nThemes (current: $current):" -ForegroundColor Cyan
        foreach ($name in ($reg.Keys | Sort-Object)) {
            $mark = if ($name -eq $current) { '* ' } else { '  ' }
            Write-Host ("  " + $mark + $name + "   " + [string]$reg[$name].Description) -ForegroundColor Gray
        }
        Write-Host "  Switch with /theme <name>.`n" -ForegroundColor DarkGray
        return
    }
    if (-not $reg.ContainsKey($arg)) {
        Write-Host ("`n• Unknown theme '" + $arg + "'. Type /theme to list.`n") -ForegroundColor Yellow
        return
    }
    $script:genAIActiveTheme = Resolve-GenAITheme -Name $arg
    if ($script:genAITuiState) {
        $tc = $false; try { $tc = [bool](Get-GenAITerminalCapability).TrueColor } catch { $tc = $false }
        $script:genAITuiState.ColorMap = Get-GenAIThemeColorMap -Theme $script:genAIActiveTheme -TrueColor:$tc
        $script:genAITuiForceRepaint = $true
    }
    Write-Host ("`n• Theme switched to: " + $arg + "`n") -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name 'theme' -Description 'List or switch the color theme (e.g. /theme nord)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAITheme -CommandInput $CommandInput
}

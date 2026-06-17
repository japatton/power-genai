function Set-GenAIVimMode {
    <#
    .SYNOPSIS
        Toggles opt-in vim keybindings for the input line (the /vimode command).
    .DESCRIPTION
        Enables or disables modal (Normal/Insert/Visual) editing of the input line. With no argument
        it toggles; 'on'/'off' (or true/false/yes/no/1/0) set it explicitly. The state lives in
        $script:genAIVimEnabled and is read by the line editor. In-session preference only.
    .PARAMETER CommandInput
        Empty to toggle, or on/off to set explicitly.
    .EXAMPLE
        /vimode
    .EXAMPLE
        /vimode on
    .NOTES
        PowerShell 7.6+. Registered as /vimode (Type 'Action').
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Flips an in-session editing preference; no system state is changed.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim().ToLowerInvariant()
    if ($arg -eq '') {
        $script:genAIVimEnabled = -not [bool]$script:genAIVimEnabled
    } elseif ($arg -in @('on', 'true', 'yes', '1')) {
        $script:genAIVimEnabled = $true
    } elseif ($arg -in @('off', 'false', 'no', '0')) {
        $script:genAIVimEnabled = $false
    } else {
        Write-Host ("`n• Usage: /vimode [on|off]`n") -ForegroundColor Yellow
        return
    }

    $stateText = if ($script:genAIVimEnabled) { 'ON  (Esc -> Normal mode; i/a to insert)' } else { 'OFF (standard editing)' }
    Write-Host ("`n• Vim mode " + $stateText + "`n") -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'vimode' -Description 'Toggle vim keybindings for the input line (/vimode [on|off])' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAIVimMode -CommandInput $CommandInput
}

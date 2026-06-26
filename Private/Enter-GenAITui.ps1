function Get-GenAITuiScreenControl {
    <#
    .SYNOPSIS
        The VT control string for entering/leaving the TUI screen, by mode.
    .DESCRIPTION
        Pure. Full mode toggles the alternate screen buffer (ESC[?1049h / ESC[?1049l). Safe mode never
        touches the alternate buffer (it is the documented trigger of the pwsh 7.6/.NET 10 ConPTY-skew
        crash): enter clears the main buffer (ESC[2J ESC[H), exit just restores color + cursor. Cursor
        hide/show and the SGR reset are emitted in both modes.
    .PARAMETER Action
        'Enter' or 'Exit'.
    .PARAMETER Safe
        $true for the no-alt-screen mode.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][ValidateSet('Enter', 'Exit')][string]$Action, [bool]$Safe)
    $e = [char]27
    if ($Action -eq 'Enter') {
        if ($Safe) { return "$e[2J$e[H$e[?25l" } else { return "$e[?1049h$e[?25l" }
    }
    if ($Safe) { return "$e[0m$e[?25h" } else { return "$e[0m$e[?25h$e[?1049l" }
}

function Enter-GenAITui {
    <#
    .SYNOPSIS
        Enters TUI mode: native input on, alternate screen, hidden cursor.
    .DESCRIPTION
        Returns $true when the TUI is live. On ANY failure nothing is left half-switched
        (input mode restored). Pair with Exit-GenAITui in finally.
    .EXAMPLE
        if (Enter-GenAITui) { try { ... } finally { Exit-GenAITui } }
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (real console required).
    #>
    [CmdletBinding()]
    param()
    $e = [char]27
    if (-not (Initialize-GenAITuiInput)) { return $false }
    try {
        try {
            $script:genAITuiSavedOutputEncoding = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        } catch { $script:genAITuiSavedOutputEncoding = $null }
        [Console]::Write((Get-GenAITuiScreenControl -Action 'Enter' -Safe ($script:genAITuiMode -eq 'Safe')))
        $script:genAITuiActive = $true
        return $true
    } catch {
        Restore-GenAITuiInput
        return $false
    }
}

function Exit-GenAITui {
    <#
    .SYNOPSIS
        Leaves TUI mode: main screen back, cursor shown, colors reset, input mode restored. Idempotent.
    .EXAMPLE
        Exit-GenAITui
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested. This MUST run even on crashes
        (callers wrap the loop in try/finally) or the user's terminal is left broken.
    #>
    [CmdletBinding()]
    param()
    $e = [char]27
    if ($script:genAITuiActive) {
        try { [Console]::Write((Get-GenAITuiScreenControl -Action 'Exit' -Safe ($script:genAITuiMode -eq 'Safe'))) } catch { Write-Verbose 'alt-screen exit write failed' }
        if ($script:genAITuiSavedOutputEncoding) {
            try { [Console]::OutputEncoding = $script:genAITuiSavedOutputEncoding } catch { Write-Verbose 'restore output encoding failed' }
            $script:genAITuiSavedOutputEncoding = $null
        }
        $script:genAITuiActive = $false
    }
    Restore-GenAITuiInput
}

function Invoke-GenAITuiModal {
    <#
    .SYNOPSIS
        Runs a scriptblock OUTSIDE the TUI (classic console), then returns to the TUI.
    .DESCRIPTION
        The shell-out modal for interactive commands that use Read-Host (e.g. /buildfeature):
        restores the console (modes + main screen + cursor), runs the script with the user's
        normal console behavior, then re-enters the TUI. The caller forces a full redraw after.
    .PARAMETER Script
        The work to run classically.
    .EXAMPLE
        Invoke-GenAITuiModal -Script { New-GenAIFeature -Description $args0 }
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (real console required).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][scriptblock]$Script)
    $e = [char]27
    [Console]::Write((Get-GenAITuiScreenControl -Action 'Exit' -Safe ($script:genAITuiMode -eq 'Safe')))
    $script:genAITuiActive = $false
    Restore-GenAITuiInput
    try {
        & $Script
    } finally {
        [void](Initialize-GenAITuiInput)
        [Console]::Write((Get-GenAITuiScreenControl -Action 'Enter' -Safe ($script:genAITuiMode -eq 'Safe')))
        $script:genAITuiActive = $true
    }
}

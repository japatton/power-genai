function Start-GenAISpinner {
    <#
    .SYNOPSIS
        Starts the status-row thinking spinner on a background thread. Returns the job or $null.
    .DESCRIPTION
        A Start-ThreadJob that rewrites ONLY the spinner cells (braille frame + ' thinking')
        at the given screen position every 80 ms inside synchronized-output brackets. The
        caller MUST stop it (Stop-GenAISpinner) before any main-thread render - the loop stops
        it in the first OnLine callback and in a finally. Returns $null (no spinner) when
        animation is disabled or ThreadJob is unavailable.
    .PARAMETER Row
        1-based screen row (the status row).
    .PARAMETER Col
        1-based screen column.
    .EXAMPLE
        $job = Start-GenAISpinner -Row ($state.Height - 1) -Col 3
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (thread + console).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Starts a background console-animation job; no system state is changed, so ShouldProcess does not apply.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseUsingScopeModifierInNewRunspaces', '',
        Justification = 'Row, Col, and Frames are passed via -ArgumentList into the thread job param() block; $using: is not needed and would cause a runtime error.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$Row,
        [Parameter(Mandatory = $true)][int]$Col
    )

    if (-not (Get-GenAITerminalCapability).Anim) { return $null }
    if (-not (Get-Command Start-ThreadJob -ErrorAction SilentlyContinue)) { return $null }
    $frames = @(0..9 | ForEach-Object { Get-GenAISpinnerFrame -Index $_ })
    return Start-ThreadJob -ScriptBlock {
        param($Row, $Col, $Frames)
        $e = [char]27
        $i = 0
        while ($true) {
            $f = $Frames[$i % 10]
            [Console]::Write("$e[?2026h$e[" + $Row + ';' + $Col + "H$e[96m" + $f + " thinking$e[0m$e[?2026l")
            $i++
            Start-Sleep -Milliseconds 80
        }
    } -ArgumentList $Row, $Col, $frames
}

function Stop-GenAISpinner {
    <#
    .SYNOPSIS
        Stops the thinking spinner and blanks its cells. Idempotent; $null-safe.
    .PARAMETER Job
        The job from Start-GenAISpinner (may be $null).
    .PARAMETER Row
        Screen row to blank (same as passed to Start).
    .PARAMETER Col
        Screen column to blank.
    .EXAMPLE
        Stop-GenAISpinner -Job $job -Row ($state.Height - 1) -Col 3
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested. Blanking matters: the spinner
        wrote outside the frame model, so the row differ does not know to repaint those cells.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Stops and removes a background console-animation job; no system state is changed, so ShouldProcess does not apply.')]
    [CmdletBinding()]
    param(
        $Job,
        [int]$Row = 0,
        [int]$Col = 0
    )

    if ($null -eq $Job) { return }
    try {
        Stop-Job -Job $Job -ErrorAction SilentlyContinue
        Remove-Job -Job $Job -Force -ErrorAction SilentlyContinue
    } catch { Write-Verbose 'spinner stop failed' }
    if ($Row -gt 0) {
        $e = [char]27
        try { [Console]::Write("$e[" + $Row + ';' + $Col + 'H' + (' ' * 11)) } catch { Write-Verbose 'spinner blank failed' }
    }
}

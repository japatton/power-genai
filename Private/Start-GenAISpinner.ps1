function Start-GenAISpinner {
    <#
    .SYNOPSIS
        Starts the status-row thinking spinner on a background thread. Returns the job or $null.
    .DESCRIPTION
        A Start-ThreadJob that rewrites ONLY the spinner cells (braille frame + a live
        Claude-Code-style status: a verb that cycles every 4 s + elapsed seconds, e.g.
        'Distilling... (12s)') at the given screen position every 80 ms inside
        synchronized-output brackets. The job inlines the Format-GenAIActivityStatus contract
        because thread jobs cannot call module functions (that duplication is deliberate; the
        pure formatter's tests are the contract). The status text is truncated then padded to
        -MaxLen so a long status can never wrap the console and smear a row. The caller MUST
        stop it (Stop-GenAISpinner) before any main-thread render - the loop stops it in the
        first OnLine callback and in a finally. Returns $null (no spinner) when animation is
        disabled or ThreadJob is unavailable.
    .PARAMETER Row
        1-based screen row (the status row).
    .PARAMETER Col
        1-based screen column.
    .PARAMETER MaxLen
        Max rendered width for the status text (truncated then padded to this width);
        floored at 11. Callers compute it from the chat-column width so the status never wraps.
    .PARAMETER Hint
        Optional trailing affordance appended as ' - <Hint>' after the elapsed seconds (e.g.
        'esc stops'), still truncated-then-padded to -MaxLen. Default '' = no hint. Callers must pass a
        hint ONLY when it is true (e.g. only when the turn is actually interruptible) so the UI never lies.
    .EXAMPLE
        $job = Start-GenAISpinner -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -MaxLen 30 -Hint 'esc stops'
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (thread + console).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Starts a background console-animation job; no system state is changed, so ShouldProcess does not apply.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseUsingScopeModifierInNewRunspaces', '',
        Justification = 'Row, Col, Frames, Verbs, StartTicks, MaxLen, and Hint are passed via -ArgumentList into the thread job param() block; $using: is not needed and would cause a runtime error.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$Row,
        [Parameter(Mandatory = $true)][int]$Col,
        [int]$MaxLen = 24,
        [string]$Hint = ''
    )

    if (-not (Get-GenAITerminalCapability).Anim) { return $null }
    if (-not (Get-Command Start-ThreadJob -ErrorAction SilentlyContinue)) { return $null }
    $frames = @(0..9 | ForEach-Object { Get-GenAISpinnerFrame -Index $_ })
    $verbs = @(Get-GenAIActivityVerbs)
    if ($MaxLen -lt 11) { $MaxLen = 11 }
    return Start-ThreadJob -ScriptBlock {
        param($Row, $Col, $Frames, $Verbs, $StartTicks, $MaxLen, $Hint)
        $e = [char]27
        $i = 0
        while ($true) {
            $f = $Frames[$i % 10]
            $sec = [int](([DateTime]::UtcNow.Ticks - $StartTicks) / 10000000)
            if ($sec -lt 0) { $sec = 0 }
            # Inlines the Format-GenAIActivityStatus contract (thread jobs cannot call module functions).
            $verb = $Verbs[[int][Math]::Floor($sec / 4) % $Verbs.Count]
            $txt = ($f + ' ' + $verb + '... (' + $sec + 's)')
            if (-not [string]::IsNullOrEmpty($Hint)) { $txt = $txt + ' - ' + $Hint }
            if ($txt.Length -gt $MaxLen) { $txt = $txt.Substring(0, $MaxLen) }
            $txt = $txt.PadRight($MaxLen)
            [Console]::Write("$e[?2026h$e[" + $Row + ';' + $Col + "H$e[96m" + $txt + "$e[0m$e[?2026l")
            $i++
            Start-Sleep -Milliseconds 80
        }
    } -ArgumentList $Row, $Col, $frames, $verbs, ([DateTime]::UtcNow.Ticks), $MaxLen, $Hint
}

function Stop-GenAISpinner {
    <#
    .SYNOPSIS
        Stops the thinking spinner and blanks its cells. Idempotent; $null-safe.
    .DESCRIPTION
        Stops/removes the spinner ThreadJob (which was rewriting the braille frame + live
        verb/elapsed status) and blanks the cells it wrote. -Len must match the -MaxLen the
        spinner was started with (floored at 11) so the whole clamped-width status is cleared,
        not just the legacy ' thinking' span.
    .PARAMETER Job
        The job from Start-GenAISpinner (may be $null).
    .PARAMETER Row
        Screen row to blank (same as passed to Start).
    .PARAMETER Col
        Screen column to blank.
    .PARAMETER Len
        Width to blank (match Start's -MaxLen); floored at 11.
    .EXAMPLE
        Stop-GenAISpinner -Job $job -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -Len 30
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
        [int]$Col = 0,
        [int]$Len = 24
    )

    if ($null -eq $Job) { return }
    try {
        Stop-Job -Job $Job -ErrorAction SilentlyContinue
        Remove-Job -Job $Job -Force -ErrorAction SilentlyContinue
    } catch { Write-Verbose 'spinner stop failed' }
    if ($Row -gt 0) {
        $e = [char]27
        try { [Console]::Write("$e[" + $Row + ';' + $Col + 'H' + (' ' * [Math]::Max(11, $Len))) } catch { Write-Verbose 'spinner blank failed' }
    }
}

function Invoke-GenAIApplyFromInstruction {
    <#
    .SYNOPSIS
        Runs the gated generate -> validate -> diff -> human-approved-write pipeline for one instruction.
    .DESCRIPTION
        Reuses the /apply helpers against an arbitrary WorkingDir/Model. Returns an outcome hashtable
        (applied/skip/decline/nochanges/gatefail/error). Writes files ONLY on the human 'y'; executes no
        code. Used by the SP4 verify fix loop (and is the shared apply core the SP3 step runner could later
        adopt).
    .NOTES
        PowerShell 7.6+. Lives in Private. No code execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes human-gated file changes; executes no code.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Instruction,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [Parameter(Mandatory = $true)][string]$Model,
        [string]$PromptLabel = 'Apply'
    )
    $spinner = $null; $spinRow = 0
    if ($script:genAITuiState) { $spinRow = [int]$script:genAITuiState.Height - 1; $spinner = Start-GenAISpinner -Row $spinRow -Col 3 }
    $changes = $null
    try {
        $ctx = Get-GenAIApplyContext -WorkingDir $WorkingDir -Instruction $Instruction
        $messages = Build-GenAIApplyMessages -Instruction $Instruction -Context $ctx
        $resp = Invoke-GenAIBuildCall -Messages $messages -Model $Model -Temperature 0.2 -MaxTokens 4000
        $changes = @(ConvertFrom-GenAIApplyResponse -Text ([string]$resp))
    } catch {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }
        return @{ Outcome = 'error'; Message = $_.Exception.Message }
    }
    if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }
    if ($changes.Count -eq 0) { return @{ Outcome = 'nochanges' } }

    $crit = Get-GenAIApplyCritique -Changes $changes
    if ($crit) { Write-GenAIOutput -Text "`nCritique:" -Color 'Cyan'; Write-GenAIOutput -Text $crit -Color 'Gray' }

    $gateFail = [System.Collections.Generic.List[string]]::new()
    foreach ($c in $changes) {
        $g = Test-GenAIApplyPowerShell -Path $c.Path -Content $c.Content
        if (-not $g.Ok) { $gateFail.Add("$($c.Path): $(@($g.Errors) -join '; ')") }
    }
    if ($gateFail.Count -gt 0) { return @{ Outcome = 'gatefail'; Errors = @($gateFail) } }

    foreach ($c in $changes) {
        $abs = Join-Path $WorkingDir ($c.Path -replace '/', '\')
        $oldLines = if (Test-Path -LiteralPath $abs) { ([System.IO.File]::ReadAllText($abs) -replace "`r`n", "`n") -split "`n" } else { @() }
        $newLines = if ([string]::IsNullOrEmpty([string]$c.Content)) { @() } else { ([string]$c.Content -replace "`r`n", "`n") -split "`n" }
        Write-GenAIOutput -Text ("`n--- " + $c.Path) -Color 'Cyan'
        foreach ($ln in (Format-GenAIGitDiffLine -DiffText ((Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"))) {
            Write-GenAIOutput -Text $ln.Text -Color $ln.Color
        }
    }
    if (-not (Test-GenAIGitRepo -RepoPath $WorkingDir).IsRepo) { Write-GenAIOutput -Text "`n• Note: the working dir is not a git repo - applying has no automatic undo." -Color 'DarkYellow' }

    $ans = (Read-GenAIPrompt -Prompt ($PromptLabel + ' ' + $changes.Count + ' file change(s)? (y apply / s skip / N stop)')).Trim().ToLower()
    if ($ans -in @('y', 'yes')) {
        $written = @(Write-GenAIApplyChangeSet -WorkingDir $WorkingDir -Changes $changes)
        return @{ Outcome = 'applied'; Written = @($written) }
    } elseif ($ans -eq 's') {
        return @{ Outcome = 'skip' }
    } else {
        return @{ Outcome = 'decline' }
    }
}

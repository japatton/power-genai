function Invoke-GenAIApply {
    <#
    .SYNOPSIS
        Draft a code change with AI, review the diff, and apply it on confirm - the /apply command.
    .DESCRIPTION
        Gathers context (@path files + repo tree), asks the gateway for a JSON change-set of full file
        contents, shows an advisory critique + a per-file diff, and on your y/N confirm auto-checkpoints
        then writes the files. PowerShell files are syntax-gated (a parse error aborts the whole apply).
        Every attempt is audited; a commit is offered afterward. Generated code is NEVER executed.
    .PARAMETER CommandInput
        The instruction (may reference files with @path).
    .EXAMPLE
        /apply add a -Verbose switch to @Get-Thing.ps1
    .NOTES
        PowerShell 7.6+. Registered as /apply.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $instruction = ([string]$CommandInput).Trim()
    if (-not $script:genAIActiveSession) { Write-GenAIOutput -Text "`n* No active session.`n" -Color 'Yellow'; return }
    if (-not $instruction) { Write-GenAIOutput -Text "`n* Usage: /apply <instruction>  (reference files with @path)`n" -Color 'Yellow'; return }
    $work = [string]$script:genAISessionWorkingDir
    $model = Get-GenAIDefaultModel

    try {
        $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction $instruction
        $messages = Build-GenAIApplyMessages -Instruction $instruction -Context $ctx
        $resp = Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 4000
        $changes = ConvertFrom-GenAIApplyResponse -Text ([string]$resp)

        $crit = Get-GenAIApplyCritique -Changes $changes
        if ($crit) { Write-GenAIOutput -Text "`nCritique:" -Color 'Cyan'; Write-GenAIOutput -Text $crit -Color 'Gray' }

        $gateFail = [System.Collections.Generic.List[string]]::new()
        $gateWarn = [System.Collections.Generic.List[string]]::new()
        foreach ($c in $changes) {
            $g = Test-GenAIApplyPowerShell -Path $c.Path -Content $c.Content
            if (-not $g.Ok) { $gateFail.Add("$($c.Path): $(@($g.Errors) -join '; ')") }
            foreach ($w in @($g.Warnings)) { $gateWarn.Add("$($c.Path): $w") }
        }
        if ($gateFail.Count -gt 0) {
            Write-GenAIOutput -Text "`n* Aborted - PowerShell syntax errors:" -Color 'Red'
            foreach ($e in $gateFail) { Write-GenAIOutput -Text "  $e" -Color 'Red' }
            Add-GenAIApplyAuditRecord -Record @{ timestampUtc = (Get-Date).ToUniversalTime().ToString('o'); user = $env:USERNAME; instruction = $instruction; model = $model; paths = @($changes.Path); decision = 'error'; checkpointId = $null }
            return
        }

        # Surfaced BEFORE the diff, so they inform the confirm rather than scroll past after it.
        # These parse cleanly, so nothing else in this pipeline would mention them.
        if ($gateWarn.Count -gt 0) {
            Write-GenAIOutput -Text "`n! Run-time traps detected (review before approving):" -Color 'Yellow'
            foreach ($w in $gateWarn) { Write-GenAIOutput -Text "  $w" -Color 'Yellow' }
        }

        foreach ($c in $changes) {
            $abs = Join-Path $work (ConvertTo-GenAINativePath $c.Path)
            $oldLines = if (Test-Path -LiteralPath $abs) { ([System.IO.File]::ReadAllText($abs) -replace "`r`n", "`n") -split "`n" } else { @() }
            $newLines = if ([string]::IsNullOrEmpty([string]$c.Content)) { @() } else { ([string]$c.Content -replace "`r`n", "`n") -split "`n" }
            Write-GenAIOutput -Text "`n--- $($c.Path)" -Color 'Cyan'
            foreach ($ln in (Format-GenAIGitDiffLine -DiffText ((Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"))) {
                Write-GenAIOutput -Text $ln.Text -Color $ln.Color
            }
        }

        $ans = Read-GenAIPrompt -Prompt "Apply $($changes.Count) file change(s)? (y/N)"
        if ($ans -notmatch '^(y|yes)$') {
            Write-GenAIOutput -Text "`n* Apply cancelled`n" -Color 'Yellow'
            Add-GenAIApplyAuditRecord -Record @{ timestampUtc = (Get-Date).ToUniversalTime().ToString('o'); user = $env:USERNAME; instruction = $instruction; model = $model; paths = @($changes.Path); decision = 'declined'; checkpointId = $null }
            return
        }

        $cp = New-GenAICheckpoint -SessionName ([string]$script:genAIActiveSession.Name) -WorkingDir $work -Label "before /apply: $instruction" -Messages @($script:genAIChatHistory)
        $existedBefore = @{}
        foreach ($c in @($changes)) { $existedBefore[[string]$c.Path] = (Test-Path -LiteralPath (Join-Path $work (ConvertTo-GenAINativePath [string]$c.Path))) }
        $written = Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes
        foreach ($p in @($written)) {
            $chg = @($changes | Where-Object { [string]$_.Path -eq [string]$p })[0]
            $lineCount = if ($chg) { @(((([string]$chg.Content) -replace "`r`n", "`n")) -split "`n").Count } else { 0 }
            Write-GenAIOutput -Text (Format-GenAIWriteAnnounce -Path ([string]$p) -Existed ([bool]$existedBefore[[string]$p]) -Lines $lineCount) -Color 'Green'
        }
        Add-GenAIApplyAuditRecord -Record @{ timestampUtc = (Get-Date).ToUniversalTime().ToString('o'); user = $env:USERNAME; instruction = $instruction; model = $model; paths = @($written); decision = 'applied'; checkpointId = $cp.Id }
        Write-GenAIOutput -Text "`n* Applied $($written.Count) file(s). Checkpoint #$($cp.Id) saved (undo: /checkpoint restore $($cp.Id)).`n" -Color 'Green'

        if ((Test-GenAIGitRepo -RepoPath $work).IsRepo) {
            $c2 = Read-GenAIPrompt -Prompt 'Commit now? (y / N / type a message)'
            if ($c2 -notmatch '^(n|no|)$') {
                $msg = if ($c2 -match '^(y|yes)$') { "apply: $instruction" } else { $c2.Trim() }
                $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
                Add-GenAIGitFile -RepoPath $work -Path $written
                $id = New-GenAIGitCommit -RepoPath $work -Message $msg -Name $name -Email "$name@localhost"
                Write-GenAIOutput -Text "`n* Committed $($id.Substring(0,7)): $msg`n" -Color 'Green'
            }
        }
    } catch {
        Add-GenAIApplyAuditRecord -Record @{ timestampUtc = (Get-Date).ToUniversalTime().ToString('o'); user = $env:USERNAME; instruction = $instruction; model = $model; paths = @(); decision = 'error'; checkpointId = $null }
        Write-GenAIOutput -Text "`n* apply: $($_.Exception.Message)`n" -Color 'Red'
    }
}

Register-GenAISlashCommand -Name 'apply' -Description 'Draft a code change with AI, review the diff, apply on confirm (/apply <instruction>)' -Type 'Action' -Action {
    param($CommandInput)
    Invoke-GenAIApply -CommandInput $CommandInput
}

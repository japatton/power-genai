function Set-GenAICheckpoint {
    <#
    .SYNOPSIS
        Save/list/restore/remove session checkpoints (conversation + workspace) - the /checkpoint command.
    .DESCRIPTION
        save [label] snapshots the working dir + conversation; list shows them; restore <id> brings both
        back (-Files = workspace only, -Chat = conversation only) after a confirm (unless -Force; workspace
        restore is additive - files added since are kept); rm <id> deletes a checkpoint record. No git.exe.
    .PARAMETER CommandInput
        The argument string after /checkpoint.
    .EXAMPLE
        /checkpoint save before refactor
    .NOTES
        PowerShell 7.6+. Registered as /checkpoint.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim()
    $sub = if ($arg) { ($arg -split '\s+', 2)[0].ToLowerInvariant() } else { 'list' }
    $rest = if ($arg -and $arg -match '\s') { ($arg -split '\s+', 2)[1] } else { '' }

    if (-not $script:genAIActiveSession) {
        Write-GenAIOutput -Text "`n* No active session.`n" -Color 'Yellow'; return
    }
    $name = [string]$script:genAIActiveSession.Name
    $work = [string]$script:genAISessionWorkingDir
    $cpDir = Get-GenAICheckpointPath -SessionName $name

    try {
        switch ($sub) {
            'save' {
                $label = $rest.Trim().Trim('"')
                $rec = New-GenAICheckpoint -SessionName $name -WorkingDir $work -Label $label -Messages @($script:genAIChatHistory)
                Write-GenAIOutput -Text "`n* Saved checkpoint #$($rec.Id) ($($rec.FileCount) files)$(if ($label) { ': ' + $label })`n" -Color 'Green'
            }
            'list' {
                $list = @(Get-GenAICheckpointList -CheckpointDir $cpDir)
                Write-GenAIOutput -Text '' -Color 'Gray'
                foreach ($ln in (Format-GenAICheckpointList -Checkpoints $list)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
                Write-GenAIOutput -Text '' -Color 'Gray'
            }
            'restore' {
                $tokens = @($rest -split '\s+' | Where-Object { $_ })
                $id = 0
                foreach ($t in $tokens) { if ($t -match '^\d+$') { $id = [int]$t; break } }
                $files = [bool]($tokens | Where-Object { $_ -match '^-files$' })
                $chat = [bool]($tokens | Where-Object { $_ -match '^-chat$' })
                $force = [bool]($tokens | Where-Object { $_ -match '^-force$' })
                if ($id -le 0) { Write-GenAIOutput -Text "`n* Usage: /checkpoint restore <id> [-Files|-Chat|-Force]`n" -Color 'Yellow'; break }
                $rec = Get-GenAICheckpointRecord -CheckpointDir $cpDir -Id $id
                if (-not $rec) { Write-GenAIOutput -Text "`n* No checkpoint #$id`n" -Color 'Red'; break }
                $doFiles = -not $chat
                $doChat = -not $files
                if ($doFiles -and -not $force) {
                    $ans = Read-GenAIPrompt -Prompt "Restore checkpoint #$id over the working dir? (additive; y/N)"
                    if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n* Restore cancelled`n" -Color 'Yellow'; break }
                }
                if ($doFiles) {
                    Restore-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath (Join-Path $cpDir 'store') -CommitId ([string]$rec.Commit)
                }
                if ($doChat) {
                    $script:genAIChatHistory = @($rec.Messages | ForEach-Object { @{ role = [string]$_.role; content = [string]$_.content } })
                    $script:genAIClaudeSessionId = $null
                }
                Save-GenAIActiveSession
                $what = if ($doFiles -and $doChat) { 'workspace + conversation' } elseif ($doFiles) { 'workspace' } else { 'conversation' }
                Write-GenAIOutput -Text "`n* Restored checkpoint #$id ($what)`n" -Color 'Green'
            }
            'rm' {
                $id = 0; if ($rest.Trim() -match '^\d+') { $id = [int]($rest.Trim() -replace '\D.*$', '') }
                if ($id -le 0) { Write-GenAIOutput -Text "`n* Usage: /checkpoint rm <id>`n" -Color 'Yellow'; break }
                if (-not (Get-GenAICheckpointRecord -CheckpointDir $cpDir -Id $id)) { Write-GenAIOutput -Text "`n* No checkpoint #$id`n" -Color 'Red'; break }
                $ans = Read-GenAIPrompt -Prompt "Delete checkpoint #${id}? (y/N)"
                if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n* Cancelled`n" -Color 'Yellow'; break }
                [void](Remove-GenAICheckpointRecord -CheckpointDir $cpDir -Id $id)
                Write-GenAIOutput -Text "`n* Removed checkpoint #$id`n" -Color 'Yellow'
            }
            default { Write-GenAIOutput -Text "`n* Unknown /checkpoint subcommand '$sub'`n" -Color 'Red' }
        }
    } catch {
        Write-GenAIOutput -Text "`n* checkpoint: $($_.Exception.Message)`n" -Color 'Red'
    }
}

Register-GenAISlashCommand -Name 'checkpoint' -Description 'Save/restore conversation+workspace snapshots (/checkpoint save|list|restore <id>|rm <id>)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAICheckpoint -CommandInput $CommandInput
}

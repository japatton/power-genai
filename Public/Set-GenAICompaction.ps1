function Set-GenAICompaction {
    <#
    .SYNOPSIS
        Compacts the conversation: summarizes older turns, keeps the recent ones (the /compact command).
    .DESCRIPTION
        Summarizes everything but the last few exchanges into a single stored summary so a long
        session can continue without losing early context (unlike the silent oldest-drop the
        token trimmer does). Provider-agnostic - the summary is produced by the fast model
        through the active provider. An optional focus hint biases the summary. The claude
        provider's server-side session is reset so its next turn re-sends the compacted history.
    .PARAMETER CommandInput
        Optional focus hint (e.g. /compact the firewall decisions).
    .EXAMPLE
        /compact
    .EXAMPLE
        /compact the RDP login investigation
    .NOTES
        PowerShell 7.6+. Registered as /compact. Local history only - one fast-model summarize call.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Rewrites the in-memory conversation history; no system state is changed.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $keepRecent = 4
    $hist = @($script:genAIChatHistory)
    if ($hist.Count -le ($keepRecent + 1)) {
        Write-Host "`n• Nothing to compact yet (need more than a few turns).`n" -ForegroundColor Yellow
        return
    }

    # Distil BEFORE compaction replaces the history: compaction's job is to summarize detail away, so
    # extracting afterward would draw on an already-lossy transcript. Placed after the "nothing to
    # compact yet" bail-out on purpose - there is nothing worth offering to distil on a no-op /compact.
    Invoke-GenAIDistillOffer -Trigger 'compact' | Out-Null

    $toSummarize = $hist[0..($hist.Count - $keepRecent - 1)]
    $focus = ([string]$CommandInput).Trim()
    $messages = Get-GenAICompactionMessages -History $toSummarize -Focus $focus

    $spinner = $null
    if ($script:genAITuiActive -and $script:genAITuiState) {
        $spinner = Start-GenAISpinner -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -MaxLen ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4)))
    }
    $summary = $null
    try {
        $summary = Invoke-GenAIBuildCall -Messages $messages -Model (Get-GenAIFastModel) -Temperature 0.2 -MaxTokens 800
    } catch {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))); $spinner = $null }
        Write-Host ("`n• Compaction failed: " + $_.Exception.Message + ". History unchanged.`n") -ForegroundColor Red
        return
    } finally {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))); $spinner = $null }
    }

    if ([string]::IsNullOrWhiteSpace([string]$summary)) {
        Write-Host "`n• Compaction produced no summary; history unchanged.`n" -ForegroundColor Red
        return
    }

    $before = $hist.Count
    $script:genAIChatHistory = Get-GenAICompactedHistory -History $hist -Summary ([string]$summary) -KeepRecent $keepRecent
    $script:genAIClaudeSessionId = $null
    $after = @($script:genAIChatHistory).Count
    Write-Host ("`n• Compacted: " + ($before - $keepRecent) + " older turns summarized; kept the last " + $keepRecent + " ($before -> $after messages).`n") -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'compact' -Description 'Summarize older turns, keep the recent ones (/compact [focus])' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAICompaction -CommandInput $CommandInput
}
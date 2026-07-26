function Invoke-GenAIRecall {
    <#
    .SYNOPSIS
        Forces a remembered fact into the next turn regardless of its relevance score (/recall).
    .DESCRIPTION
        The lexical scorer is deliberately imprecise - it cannot match paraphrases. /recall is the
        escape hatch that makes that imprecision acceptable: name a fact and its full body is injected
        into the NEXT turn whatever it scores, using /attach's one-shot semantics (consumed by the
        next turn, not sticky).

        Bare /recall lists what is currently queued. An unknown name queues nothing and says so.
        No AI call.
    .PARAMETER CommandInput
        A memory name, or empty to list the queue.
    .EXAMPLE
        Invoke-GenAIRecall -CommandInput 'pester-5-pinned'
    .NOTES
        PowerShell 7.6+. Registered as the /recall slash command.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Queues an in-memory, one-shot recall request at explicit user request.')]
    [CmdletBinding()]
    param([string]$CommandInput = '')

    if ($null -eq $script:genAIRecallForced) { $script:genAIRecallForced = @() }
    $name = ([string]$CommandInput).Trim()

    if ([string]::IsNullOrWhiteSpace($name)) {
        $q = @($script:genAIRecallForced)
        if ($q.Count -eq 0) {
            Write-Host "`n• Nothing queued. Usage: /recall <name> (see /memory list).`n" -ForegroundColor Yellow
        } else {
            Write-Host "`nQueued for the next turn: $($q -join ', ')`n" -ForegroundColor Cyan
        }
        return
    }

    $match = @(@($script:GenAIMemory) | Where-Object { [string]$_.Name -eq $name }) | Select-Object -First 1
    if (-not $match) {
        Write-Host "`n• No memory named '$name'. Try /memory list.`n" -ForegroundColor Yellow
        return
    }
    if (@($script:genAIRecallForced) -notcontains $name) {
        $script:genAIRecallForced = @(@($script:genAIRecallForced) + $name)
    }
    Write-Host "`n• '$name' will be recalled in full on your next message.`n" -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name "recall" -Description "Force a remembered fact into the next turn (/recall <name>)" -Type "Action" -Action {
    param($CommandInput)
    Invoke-GenAIRecall -CommandInput $CommandInput
}

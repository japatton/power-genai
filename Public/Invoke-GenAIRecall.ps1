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
        `/recall clear` empties the queue and reports what was dropped, mirroring /attach clear - a
        queued recall is otherwise uncancellable, and it would go on to spend up to 6000 characters of
        the standing prompt on a fact the user changed their mind about. `clear` is matched before the
        store lookup, so a memory literally named 'clear' cannot be recalled by name; that name is
        six-words-derived prose, and the collision is worth the cancel path (use a different name, or
        /memory show it).
        No AI call.
    .PARAMETER CommandInput
        A memory name, `clear` to empty the queue, or empty to list it.
    .EXAMPLE
        Invoke-GenAIRecall -CommandInput 'pester-5-pinned'
    .EXAMPLE
        Invoke-GenAIRecall -CommandInput 'clear'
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
            Write-Host "`n• Nothing queued. Usage: /recall <name> (see /memory list), /recall clear.`n" -ForegroundColor Yellow
        } else {
            Write-Host "`nQueued for the next turn: $($q -join ', ')`n" -ForegroundColor Cyan
        }
        return
    }

    if ($name -eq 'clear') {
        $dropped = @($script:genAIRecallForced)
        $script:genAIRecallForced = @()
        if ($dropped.Count -eq 0) {
            Write-Host "`n• Nothing was queued.`n" -ForegroundColor Yellow
        } else {
            Write-Host "`n• Recall queue cleared: $($dropped -join ', ').`n" -ForegroundColor Cyan
        }
        return
    }

    $match = @(@($script:GenAIMemory) | Where-Object { [string]$_.Name -eq $name }) | Select-Object -First 1
    if (-not $match) {
        Write-Host "`n• No memory named '$name'. Try /memory list.`n" -ForegroundColor Yellow
        return
    }
    # Queue the STORED (canonical, lowercased) name, not the user's typed casing: -eq above is
    # ordinal-ignorecase so 'Pester-Pin' matches the stored 'pester-pin', but the -Force set consumed
    # by Select-GenAIRecalledMemory is a default (ordinal, case-SENSITIVE) HashSet[string] - queuing
    # the raw input would never match during force-selection, silently defeating the whole command
    # while still claiming success below. Using the canonical name also keeps the dedup check
    # (-notcontains, also ordinal-ignorecase) from wedging: a mismatched-case entry would otherwise
    # block a later correctly-cased /recall as "already queued" with no way to fix it.
    $canonicalName = [string]$match.Name
    if (@($script:genAIRecallForced) -notcontains $canonicalName) {
        $script:genAIRecallForced = @(@($script:genAIRecallForced) + $canonicalName)
    }
    Write-Host "`n• '$canonicalName' will be recalled in full on your next message.`n" -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name "recall" -Description "Force a remembered fact into the next turn (/recall <name>|clear)" -Type "Action" -Action {
    param($CommandInput)
    Invoke-GenAIRecall -CommandInput $CommandInput
}

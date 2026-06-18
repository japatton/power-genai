function Invoke-GenAIRewindMessages {
    <#
    .SYNOPSIS
        Pure helper that trims the last N conversation exchanges from a message array.
    .DESCRIPTION
        Removes from the END of the supplied message array. An "exchange" is one trailing
        assistant turn plus the user turn(s) leading to it: per requested count, trailing
        non-system messages are popped down to and including the last 'user' message, having
        removed exactly one 'assistant' message along the way. Leading 'system' context turns
        are never removed. If the history empties or only 'system' turns remain, trimming stops
        early. This function is pure: it does not read or write any $script: state and returns a
        brand new array (it never mutates the input).
    .PARAMETER Messages
        The conversation history: an array of hashtables shaped @{ role='user'|'assistant'|'system'; content='...' }.
    .PARAMETER Count
        How many trailing exchanges to remove. Values less than 1 are treated as 0 (no change).
    .EXAMPLE
        Invoke-GenAIRewindMessages -Messages $history -Count 1
        Returns $history with its last user/assistant exchange removed.
    .NOTES
        PowerShell 7.6+. Kept pure and side-effect free so it is trivially unit-testable.
        Invoke-GenAIRewind calls this against $script:genAIChatHistory.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Operates on a collection of Messages; the plural noun reflects the parameter it trims.')]
    [CmdletBinding()]
    param(
        [object[]]$Messages,
        [int]$Count
    )

    if ($null -eq $Messages -or $Messages.Count -eq 0) {
        return @()
    }

    # Work on a mutable copy so the input array is never mutated.
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($m in $Messages) { $list.Add($m) }

    if ($Count -lt 1) {
        return $list.ToArray()
    }

    for ($i = 0; $i -lt $Count; $i++) {
        # Stop if nothing remains but leading system turns (or nothing at all).
        $hasNonSystem = $false
        foreach ($m in $list) {
            if ($m.role -ne 'system') { $hasNonSystem = $true; break }
        }
        if (-not $hasNonSystem) { break }

        $removedAssistant = $false
        while ($list.Count -gt 0) {
            $last = $list[$list.Count - 1]
            if ($last.role -eq 'system') {
                # Reached a leading system turn; preserve it and stop this exchange.
                break
            }
            $list.RemoveAt($list.Count - 1)
            if ($last.role -eq 'assistant') {
                $removedAssistant = $true
            }
            elseif ($last.role -eq 'user' -and $removedAssistant) {
                # Removed the user turn that led to the assistant turn: exchange complete.
                break
            }
        }
    }

    return $list.ToArray()
}

function Invoke-GenAIRewind {
    <#
    .SYNOPSIS
        Undoes the last N conversation exchanges (the /rewind command).
    .DESCRIPTION
        Removes the last N user/assistant exchanges from the in-memory conversation history
        $script:genAIChatHistory, letting the user back out recent turns and re-ask. Leading
        'system' context turns are preserved. The trimming logic lives in the pure helper
        Invoke-GenAIRewindMessages. After a successful rewind, $script:genAILastUsage is cleared
        because the previous token usage no longer reflects the current history.
    .PARAMETER CommandInput
        Optional. The number of exchanges to rewind, as text. Empty means 1. A non-empty value
        that is not a positive integer prints a warning and leaves history unchanged.
    .EXAMPLE
        Invoke-GenAIRewind -CommandInput ''
        Rewinds the single most recent exchange.
    .EXAMPLE
        Invoke-GenAIRewind -CommandInput '3'
        Rewinds the last three exchanges.
    .NOTES
        PowerShell 7.6+. Registered as the /rewind slash command (Action type). Edits only the
        in-memory session history; no system state is changed.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'In-memory session history edit; no system state changes.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $count = 1
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) {
        $parsed = 0
        if (-not [int]::TryParse($CommandInput.Trim(), [ref]$parsed) -or $parsed -lt 1) {
            Write-Host ("`n• /rewind expects a positive whole number (e.g. /rewind 2).`n") -ForegroundColor Yellow
            return
        }
        $count = $parsed
    }

    if ($null -eq $script:genAIChatHistory -or @($script:genAIChatHistory).Count -eq 0) {
        Write-Host ("`n• Nothing to rewind.`n") -ForegroundColor Yellow
        return
    }

    $before = @($script:genAIChatHistory)
    $after = @(Invoke-GenAIRewindMessages -Messages $before -Count $count)
    $removed = $before.Count - $after.Count

    if ($removed -le 0) {
        Write-Host ("`n• Nothing to rewind.`n") -ForegroundColor Yellow
        return
    }

    $script:genAIChatHistory = $after
    if (Get-Variable -Name 'genAILastUsage' -Scope script -ErrorAction SilentlyContinue) {
        $script:genAILastUsage = $null
    }

    $label = if ($count -eq 1) { 'exchange' } else { 'exchanges' }
    $msgWord = if ($removed -eq 1) { 'message' } else { 'messages' }
    Write-Host (
        "`n• Rewound $count $label (removed $removed $msgWord, $($after.Count) remain).`n"
    ) -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name 'rewind' -Description 'Undo the last n exchanges (default 1)' -Type 'Action' -Action {
    param($CommandInput)
    Invoke-GenAIRewind -CommandInput $CommandInput
}

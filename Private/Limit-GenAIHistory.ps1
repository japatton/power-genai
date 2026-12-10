function Limit-GenAIHistory {
    <#
    .SYNOPSIS
        Trims a conversation to fit an approximate token budget before it is sent to the gateway.
    .DESCRIPTION
        Pure helper. Returns a subset of the message list that fits within MaxApproxTokens while:
        (1) always keeping every 'system' message (user-set /context that should persist),
        (2) keeping the most recent contiguous run of non-system turns that fits the remaining budget,
        (3) always keeping the newest message even if it alone exceeds the budget,
        (4) preserving the original message order,
        (5) never starting the kept run on an assistant reply: when the trim boundary falls
            between a question and its answer, the orphaned answer is dropped too. A reply with
            no question in front of it is context the model cannot use, and stricter backends
            reject a conversation whose first turn is the assistant's.
        Token size is approximated as ceil(content.Length / 4) + 4 per message (no tokenizer needed).
        Does not mutate the input. Callers keep the full history for the session and send the trimmed
        view returned here.
    .PARAMETER Messages
        The ordered conversation (each item a hashtable/object with 'role' and 'content').
    .PARAMETER MaxApproxTokens
        Approximate token budget for the returned subset (default 12000). Callers on the chat
        path pass Get-GenAIHistoryBudget; this default exists only for direct use.
    .EXAMPLE
        $send = Limit-GenAIHistory -Messages (@($history) + $newTurn) -MaxApproxTokens 12000
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [object[]]$Messages = @(),
        [int]$MaxApproxTokens = 12000
    )

    if (-not $Messages -or $Messages.Count -eq 0) { return @() }

    $estimate = { param($m) [Math]::Ceiling((([string]$m.content).Length) / 4.0) + 4 }

    $total = 0
    foreach ($m in $Messages) { $total += (& $estimate $m) }
    # Return the messages as a plain list; callers wrap the call in @(...) to collect a flat array.
    # (A leading-comma return PLUS the caller's @() would double-wrap into a nested [[...]] array,
    # which serializes 'messages' as an array-of-arrays and makes the gateway 502.)
    if ($total -le $MaxApproxTokens) { return @($Messages) }

    $keep = New-Object 'System.Collections.Generic.HashSet[int]'

    # System messages are always retained; tally their cost first.
    $sysTokens = 0
    for ($i = 0; $i -lt $Messages.Count; $i++) {
        if ([string]$Messages[$i].role -eq 'system') {
            [void]$keep.Add($i)
            $sysTokens += (& $estimate $Messages[$i])
        }
    }

    $budget = $MaxApproxTokens - $sysTokens
    if ($budget -lt 0) { $budget = 0 }

    # Walk non-system messages newest -> oldest, keeping a recent contiguous run within budget.
    $running = 0
    $keptNewest = $false
    for ($i = $Messages.Count - 1; $i -ge 0; $i--) {
        if ([string]$Messages[$i].role -eq 'system') { continue }
        $t = (& $estimate $Messages[$i])
        if (-not $keptNewest) {
            [void]$keep.Add($i); $running += $t; $keptNewest = $true     # newest is always kept
        }
        elseif (($running + $t) -le $budget) {
            [void]$keep.Add($i); $running += $t
        }
        else {
            break                                                       # older turns won't fit
        }
    }

    # (5) The oldest kept turn must not be an orphaned assistant reply. Only when something was
    # actually cut in front of it, and never the newest message (rule 3 outranks this one).
    $oldest = -1; $newest = -1; $cutBefore = $false
    for ($i = 0; $i -lt $Messages.Count; $i++) {
        if ([string]$Messages[$i].role -eq 'system') { continue }
        if ($keep.Contains($i)) { if ($oldest -lt 0) { $oldest = $i }; $newest = $i }
        elseif ($oldest -lt 0) { $cutBefore = $true }
    }
    if ($cutBefore -and $oldest -ge 0 -and $oldest -ne $newest -and [string]$Messages[$oldest].role -eq 'assistant') {
        [void]$keep.Remove($oldest)
    }

    # Reassemble in original order.
    $result = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Messages.Count; $i++) {
        if ($keep.Contains($i)) { $result.Add($Messages[$i]) }
    }
    return $result.ToArray()
}

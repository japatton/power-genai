function Limit-GenAIHistory {
    <#
    .SYNOPSIS
        Trims a conversation to fit an approximate token budget before it is sent to the gateway.
    .DESCRIPTION
        Pure helper. Returns a subset of the message list that fits within MaxApproxTokens while:
        (1) always keeping every 'system' message (user-set /context that should persist),
        (2) keeping the most recent contiguous run of non-system turns that fits the remaining budget,
        (3) always keeping the newest message even if it alone exceeds the budget,
        (4) preserving the original message order.
        Token size is approximated as ceil(content.Length / 4) + 4 per message (no tokenizer needed).
        Does not mutate the input. Callers keep the full history for the session and send the trimmed
        view returned here.
    .PARAMETER Messages
        The ordered conversation (each item a hashtable/object with 'role' and 'content').
    .PARAMETER MaxApproxTokens
        Approximate token budget for the returned subset (default 12000).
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

    # Reassemble in original order.
    $result = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Messages.Count; $i++) {
        if ($keep.Contains($i)) { $result.Add($Messages[$i]) }
    }
    return $result.ToArray()
}

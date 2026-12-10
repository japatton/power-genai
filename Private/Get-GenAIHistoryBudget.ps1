function Get-GenAIHistoryBudget {
    <#
    .SYNOPSIS
        The approximate-token budget the outbound conversation is trimmed to. The ONE owner of it.
    .DESCRIPTION
        Resolved in this order, first valid value wins:
          1. -Requested, when positive (Start-GenAIChat -MaxHistoryTokens, remembered for the
             session in $script:genAIHistoryBudgetOverride);
          2. $env:POWERGENAI_HISTORY_TOKENS, when it parses to an integer in 1000..2000000
             (anything else is ignored - a typo must not silently send nothing, or everything);
          3. the active provider's HistoryTokens (Get-GenAIProviderRegistry) - no active
             provider means the default gateway, exactly as Get-GenAIProviderRequest reads it;
          4. 12000, for a provider entry that names no budget.

        The budget used to be a literal 12000 in five places, whatever the model. On the default
        large-context gateway model that dropped an attached 60 KB file from the very next
        question, and /context reported against its own copy of the number. Every reader now asks
        here, so the trim and the meter cannot disagree.

        It is a budget in the same chars/4 estimate Limit-GenAIHistory uses, not real tokens, and
        it bounds the conversation only: the system prompt is added on top (see /context).
    .PARAMETER Requested
        An explicit budget from the caller; zero or negative means "not specified".
    .EXAMPLE
        Get-GenAIHistoryBudget -Requested ([int]$script:genAIHistoryBudgetOverride)
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads env and module state; no side effects.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param([int]$Requested = 0)

    if ($Requested -gt 0) { return $Requested }
    $fromEnv = 0
    if ([int]::TryParse([string]$env:POWERGENAI_HISTORY_TOKENS, [ref]$fromEnv) -and $fromEnv -ge 1000 -and $fromEnv -le 2000000) {
        return $fromEnv
    }
    $provider = $script:genAIProvider
    if (-not $provider) { $provider = (Get-GenAIProviderRegistry).stark }
    if ([int]$provider.HistoryTokens -gt 0) { return [int]$provider.HistoryTokens }
    return 12000
}

function Get-GenAIHistoryTrimNotice {
    <#
    .SYNOPSIS
        Decides whether this turn's trim is worth telling the human about, and what to say.
    .DESCRIPTION
        Pure. Compares the full outbound conversation with what Limit-GenAIHistory kept. Dropped
        messages are always the OLDEST non-system ones, so "what was dropped" is a count, and
        "what is newly dropped" is the slice past the previous turn's count.

        Says something in exactly two cases, because a line on every turn of a long chat is noise
        nobody reads:
          - the first turn that drops anything (the conversation has just outgrown the budget);
          - any later turn that newly drops a message carrying an attached file - the case that
            matters, since the model silently stops seeing a file the human is still asking about.
        Otherwise Text is ''.

        -Previous is this function's own last result. It carries the first non-system message
        OBJECT, so a replaced history (/clear, /compact, /rewind, a session switch - every one
        builds new message objects) is recognised by reference and starts the count again, without
        any of those ten call sites having to remember to reset anything.
    .PARAMETER Messages
        The full outbound conversation (history + the new user turn).
    .PARAMETER Sent
        What Limit-GenAIHistory returned for it.
    .PARAMETER Budget
        The budget it was trimmed to (for the message text).
    .PARAMETER Previous
        The previous turn's result from this function, or $null.
    .EXAMPLE
        $script:genAIHistoryTrim = Get-GenAIHistoryTrimNotice -Messages $outbound -Sent $send -Budget $b -Previous $script:genAIHistoryTrim
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [object[]]$Messages = @(),
        [object[]]$Sent = @(),
        [int]$Budget = 0,
        [hashtable]$Previous = $null
    )

    $chat = @($Messages | Where-Object { [string]$_.role -ne 'system' })
    $sentChat = @($Sent | Where-Object { [string]$_.role -ne 'system' })
    $dropped = [Math]::Max(0, $chat.Count - $sentChat.Count)
    $first = if ($chat.Count -gt 0) { $chat[0] } else { $null }
    $result = @{ First = $first; Dropped = $dropped; Text = '' }
    if ($dropped -eq 0) { return $result }

    $before = 0
    if ($Previous -and $null -ne $Previous.First -and [object]::ReferenceEquals($Previous.First, $first)) {
        $before = [Math]::Min([int]$Previous.Dropped, $dropped)
    }
    $files = [System.Collections.Generic.List[string]]::new()
    for ($i = $before; $i -lt $dropped; $i++) {
        $m = [regex]::Match([string]$chat[$i].content, '\A\[Attached file: ([^\]\r\n]+)\]')
        if ($m.Success) { $files.Add($m.Groups[1].Value) }
    }
    if ($before -gt 0 -and $files.Count -eq 0) { return $result }

    $text = "  Context: the $dropped oldest message(s) are no longer sent (history budget ~$Budget tokens)."
    if ($files.Count -gt 0) {
        $text += " That now includes the attached file $(@($files) -join ', ') - /attach it again if you still need it."
    }
    $text += ' /compact keeps a summary instead; /context shows the meter.'
    $result.Text = $text
    return $result
}

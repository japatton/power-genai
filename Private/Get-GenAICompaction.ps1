function Get-GenAICompactionMessages {
    <#
    .SYNOPSIS
        Builds the summarizer request that condenses a stretch of conversation history.
    .DESCRIPTION
        Pure. Returns an OpenAI-style messages array: a system instruction to compress the
        conversation faithfully (key decisions, facts, names, open questions; concise) plus a
        single user message holding the role-tagged transcript to summarize. An optional focus
        hint biases the summary toward a topic.
    .PARAMETER History
        The conversation turns to summarize (@{ role; content }).
    .PARAMETER Focus
        Optional topic to emphasize.
    .EXAMPLE
        Get-GenAICompactionMessages -History $old -Focus 'the firewall config'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns an OpenAI-style messages array; the plural matches the collection it builds.')]
    [CmdletBinding()]
    param(
        $History = @(),
        [string]$Focus = ''
    )

    $instruction = "You compress conversations into a faithful summary. Preserve key decisions, facts, names, identifiers, and unresolved questions. Be concise (aim for under 600 tokens). Output ONLY the summary, no preamble."
    if (-not [string]::IsNullOrWhiteSpace($Focus)) {
        $instruction += " Focus on: " + $Focus.Trim() + "."
    }

    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($m in @($History)) { $parts.Add(("[" + $m.role + "] " + [string]$m.content)) }
    $transcript = $parts -join "`n"

    return @(
        @{ role = 'system'; content = $instruction },
        @{ role = 'user'; content = ("Summarize this conversation:`n`n" + $transcript) }
    )
}

function Get-GenAICompactedHistory {
    <#
    .SYNOPSIS
        Replaces history with a summary message plus the most recent turns verbatim.
    .DESCRIPTION
        Pure. Returns a new history array: a single system-role message carrying the summary,
        followed by the last KeepRecent entries of the ORIGINAL history unchanged. Shorter
        histories keep whatever they have.
    .PARAMETER History
        The full original history (@{ role; content }).
    .PARAMETER Summary
        The summary text for the prepended system message.
    .PARAMETER KeepRecent
        How many trailing raw messages to keep verbatim (default 4 = ~2 exchanges).
    .EXAMPLE
        $script:genAIChatHistory = Get-GenAICompactedHistory -History $script:genAIChatHistory -Summary $s -KeepRecent 4
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $History = @(),
        [string]$Summary = '',
        [int]$KeepRecent = 4
    )

    $all = @($History)
    $tail = if ($all.Count -le $KeepRecent) { $all } else { $all[($all.Count - $KeepRecent)..($all.Count - 1)] }
    $summaryMsg = @{ role = 'system'; content = ("[Earlier conversation summary]`n" + $Summary) }
    return @($summaryMsg) + @($tail)
}

function Get-GenAIContextMeter {
    <#
    .SYNOPSIS
        Estimates how full the conversation context window is against the outbound token budget.
    .DESCRIPTION
        Pure helper for the /context window meter. Uses the same per-message approximation as
        Limit-GenAIHistory (ceil(content.Length / 4) + 4 tokens each) to estimate the current
        conversation size, and reports it against a budget (the outbound trim budget, default 12000).
        Also estimates the standing-prompt size (POWERGENAI.md + memory index + role, from
        Get-GenAISystemPrompt) using the same ceil(length / 4) approximation, with no per-message
        overhead - standing context is never trimmed, so it is reported beside the history figure
        rather than folded into it.
        Returns @{ Messages; Tokens; Budget; Percent; StandingTokens; TotalTokens } where Percent is
        clamped to 0..100. Messages/Tokens/Budget/Percent keep their exact pre-existing meaning.
    .PARAMETER Messages
        The conversation messages (each a hashtable/object with a 'content' field).
    .PARAMETER Budget
        Approximate token budget the outbound history is trimmed to (default 12000).
    .PARAMETER StandingPrompt
        The standing system prompt text (typically Get-GenAISystemPrompt's output). Defaults to
        empty, which reports zero standing tokens.
    .EXAMPLE
        Get-GenAIContextMeter -Messages $script:genAIChatHistory -Budget 12000 -StandingPrompt (Get-GenAISystemPrompt)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: no I/O, no state mutation.
    #>
    [CmdletBinding()]
    param(
        [object[]]$Messages = @(),
        [int]$Budget = 12000,
        [string]$StandingPrompt = ''
    )

    $est = { param($m) [Math]::Ceiling((([string]$m.content).Length) / 4.0) + 4 }
    $tokens = 0
    foreach ($m in @($Messages)) { $tokens += (& $est $m) }
    $tokens = [int]$tokens
    $pct = if ($Budget -gt 0) { [Math]::Min(100, [int][Math]::Round(100.0 * $tokens / $Budget)) } else { 0 }
    # Standing context (POWERGENAI.md + memory index + role) is NEVER trimmed, so it is reported
    # beside the history figure rather than folded into it - the 12000 budget is the history-trim
    # budget specifically. Same 4-chars-per-token approximation, no per-message overhead.
    $standing = if ([string]::IsNullOrEmpty($StandingPrompt)) { 0 } else { [int][Math]::Ceiling($StandingPrompt.Length / 4.0) }
    return @{
        Messages = @($Messages).Count; Tokens = $tokens; Budget = [int]$Budget; Percent = $pct
        StandingTokens = $standing; TotalTokens = ($tokens + $standing)
    }
}

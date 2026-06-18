function Get-GenAIContextMeter {
    <#
    .SYNOPSIS
        Estimates how full the conversation context window is against the outbound token budget.
    .DESCRIPTION
        Pure helper for the /context window meter. Uses the same per-message approximation as
        Limit-GenAIHistory (ceil(content.Length / 4) + 4 tokens each) to estimate the current
        conversation size, and reports it against a budget (the outbound trim budget, default 12000).
        Returns @{ Messages; Tokens; Budget; Percent } where Percent is clamped to 0..100.
    .PARAMETER Messages
        The conversation messages (each a hashtable/object with a 'content' field).
    .PARAMETER Budget
        Approximate token budget the outbound history is trimmed to (default 12000).
    .EXAMPLE
        Get-GenAIContextMeter -Messages $script:genAIChatHistory -Budget 12000
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: no I/O, no state mutation.
    #>
    [CmdletBinding()]
    param(
        [object[]]$Messages = @(),
        [int]$Budget = 12000
    )

    $est = { param($m) [Math]::Ceiling((([string]$m.content).Length) / 4.0) + 4 }
    $tokens = 0
    foreach ($m in @($Messages)) { $tokens += (& $est $m) }
    $tokens = [int]$tokens
    $pct = if ($Budget -gt 0) { [Math]::Min(100, [int][Math]::Round(100.0 * $tokens / $Budget)) } else { 0 }
    return @{ Messages = @($Messages).Count; Tokens = $tokens; Budget = [int]$Budget; Percent = $pct }
}

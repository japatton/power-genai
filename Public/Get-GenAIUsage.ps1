function Get-GenAIUsage {
    <#
    .SYNOPSIS
        Shows token usage for the session - the running ledger plus the last reply (/usage, /cost).
    .DESCRIPTION
        Prints the per-session token ledger accumulated by Add-GenAISessionUsage
        ($script:genAISessionUsage: Turns + prompt/completion/total sums) and the last reply's usage
        ($script:genAILastUsage via Format-GenAITokenUsage). With -Cost it adds a note that the
        genai.mil gateway does not expose pricing, so a dollar figure cannot be computed. This command
        is local and read-only; it never reaches the gateway.
    .PARAMETER Cost
        Show the /cost variant: the same ledger plus a note about pricing not being available.
    .EXAMPLE
        Get-GenAIUsage
        Prints the session token ledger and the last reply's usage.
    .EXAMPLE
        Get-GenAIUsage -Cost
        Same ledger, plus a note that the gateway does not expose pricing.
    .NOTES
        PowerShell 7.6+. Registered as the /usage and /cost slash commands (Action type). Token sums
        only advance on turns where the provider reported usage (streaming reports usage when /tokens
        is on; CLI providers report none).
    #>
    [CmdletBinding()]
    param([switch]$Cost)

    $u = $script:genAISessionUsage
    if (-not $u) { $u = @{ Turns = 0; prompt_tokens = 0; completion_tokens = 0; total_tokens = 0 } }

    Write-Host "`nSession usage" -ForegroundColor Cyan
    Write-Host ("  Turns:             {0}" -f [int]$u.Turns) -ForegroundColor Gray
    Write-Host ("  Prompt tokens:     {0}" -f [int]$u.prompt_tokens) -ForegroundColor Gray
    Write-Host ("  Completion tokens: {0}" -f [int]$u.completion_tokens) -ForegroundColor Gray
    Write-Host ("  Total tokens:      {0}" -f [int]$u.total_tokens) -ForegroundColor Gray
    # Printed only when the provider reported it at least once this session (the key is absent
    # otherwise): a "0" here must mean "reported, and nothing was cached", never "not reported".
    if ($u.ContainsKey('cached_tokens')) {
        $pct = if ([int]$u.prompt_tokens -gt 0) { [int][Math]::Round(100.0 * [int]$u.cached_tokens / [int]$u.prompt_tokens) } else { 0 }
        Write-Host ("  Cached prompt:     {0} ({1}% of prompt tokens served from the provider's cache)" -f [int]$u.cached_tokens, $pct) -ForegroundColor Gray
    }

    $last = Format-GenAITokenUsage -Usage $script:genAILastUsage
    if ($last) {
        Write-Host ("  Last reply:        " + ($last -replace '^\[tokens\]\s*', '')) -ForegroundColor DarkGray
    }

    if ([int]$u.total_tokens -eq 0) {
        Write-Host "  (Token sums advance when the provider reports usage; turn /tokens on to capture it while streaming.)" -ForegroundColor DarkGray
    }

    if ($Cost) {
        Write-Host "  Cost: not available - the genai.mil gateway does not expose pricing." -ForegroundColor DarkGray
    }
    Write-Host ""
}

Register-GenAISlashCommand -Name 'usage' -Description 'Show session token usage (turns + token totals)' -Type 'Action' -Action {
    Get-GenAIUsage
}

Register-GenAISlashCommand -Name 'cost' -Description 'Show session token usage with a pricing note' -Type 'Action' -Action {
    Get-GenAIUsage -Cost
}

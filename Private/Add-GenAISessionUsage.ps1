function Get-GenAIUsageCachedToken {
    <#
    .SYNOPSIS
        How many prompt tokens the provider says it served from its cache, or $null if it did not say.
    .DESCRIPTION
        Reads usage.prompt_tokens_details.cached_tokens (the OpenAI-compatible spelling). $null -
        not 0 - when the field is absent, because "the gateway does not report caching" and "the
        gateway reported zero cached tokens" are different facts and /usage prints them differently.
        This is the measurement for one open question: whether the gateway caches a repeated
        prompt prefix at all. Until a real session shows a non-zero figure here, reordering the
        prompt to protect a cache is guesswork.
    .PARAMETER Usage
        The provider usage object, or $null.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param($Usage)
    if ($null -eq $Usage) { return $null }
    $details = $Usage.prompt_tokens_details
    if ($null -eq $details -or $null -eq $details.cached_tokens) { return $null }
    return [int]$details.cached_tokens
}

function Add-GenAISessionUsage {
    <#
    .SYNOPSIS
        Accumulates one turn's token usage into the running per-session usage ledger.
    .DESCRIPTION
        Called once per successful AI turn by Invoke-GenAIChatTurn. Lazily initializes
        $script:genAISessionUsage (Turns + prompt/completion/total token sums), increments the turn
        count, and adds whatever token fields the usage object carries. Usage may be $null (CLI
        providers, or streaming without include_usage), in which case only the turn count advances.
    .PARAMETER Usage
        The provider usage object (with optional prompt_tokens/completion_tokens/total_tokens), or $null.
    .EXAMPLE
        Add-GenAISessionUsage -Usage $script:genAILastUsage
    .NOTES
        PowerShell 7.6+. Private (not exported). Mutates the session script-scope ledger.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'In-memory session ledger update; no system state changes.')]
    [CmdletBinding()]
    param($Usage)

    if (-not $script:genAISessionUsage) {
        $script:genAISessionUsage = @{ Turns = 0; prompt_tokens = 0; completion_tokens = 0; total_tokens = 0 }
    }
    $script:genAISessionUsage.Turns++
    if ($null -ne $Usage) {
        if ($null -ne $Usage.prompt_tokens)     { $script:genAISessionUsage.prompt_tokens     += [int]$Usage.prompt_tokens }
        if ($null -ne $Usage.completion_tokens) { $script:genAISessionUsage.completion_tokens += [int]$Usage.completion_tokens }
        if ($null -ne $Usage.total_tokens)      { $script:genAISessionUsage.total_tokens      += [int]$Usage.total_tokens }
        $cached = Get-GenAIUsageCachedToken -Usage $Usage
        if ($null -ne $cached) { $script:genAISessionUsage.cached_tokens = [int]$script:genAISessionUsage.cached_tokens + $cached }
    }
}

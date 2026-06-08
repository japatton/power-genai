function Protect-GenAISensitiveText {
    <#
    .SYNOPSIS
        Redacts likely secrets from text before it is sent to the gateway.
    .DESCRIPTION
        Replaces the values of common secret-bearing tokens (password / passwd / pwd / token / secret
        / apikey / api_key / client_secret = ...) and 'Bearer <token>' with [REDACTED]. Best-effort
        (not a guarantee) - it reduces accidental credential leakage from command lines and config
        text that triage commands send to the gateway. Pure.
    .PARAMETER Text
        The text to scrub.
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Text)

    if ([string]::IsNullOrEmpty($Text)) { return $Text }

    $keyPattern = '(?i)((?:password|passwd|pwd|token|secret|apikey|api[-_]?key|client[-_]?secret)\s*[:=]\s*)("[^"]*"|''[^'']*''|\S+)'
    $out = [regex]::Replace($Text, $keyPattern, '${1}[REDACTED]')
    $out = [regex]::Replace($out, '(?i)(bearer\s+)\S+', '${1}[REDACTED]')
    return $out
}

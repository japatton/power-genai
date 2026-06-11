function Get-GenAIGatewayErrorHint {
    <#
    .SYNOPSIS
        Maps a gateway failure to a friendly hint using the documented STARK API error semantics.
    .DESCRIPTION
        Pure core: given an HTTP status code (and optional headers/message), returns
        @{ Status; Hint; RetryAfterSeconds }. The -ErrorRecord parameter set extracts the status
        and headers from a WebException response, then delegates to the pure core. Hints follow
        the STARK OpenAPI spec: 400 invalid body, 401 auth, 403 model scope, 404 model not
        enabled, 429 rate limit (Retry-After honoured, capped at 30s), 502 upstream LLM error.
        RetryAfterSeconds is always present in the result (0 when no usable Retry-After header).
    .PARAMETER StatusCode
        The HTTP status code (0/absent = unknown).
    .PARAMETER Headers
        Optional response headers (hashtable or WebHeaderCollection); used for Retry-After.
    .PARAMETER Message
        Optional raw exception message, used when the status is unknown.
    .PARAMETER ErrorRecord
        An ErrorRecord whose exception may be a WebException with a response.
    .EXAMPLE
        $hint = Get-GenAIGatewayErrorHint -ErrorRecord $_
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding(DefaultParameterSetName = 'Raw')]
    param(
        [Parameter(ParameterSetName = 'Raw')][int]$StatusCode = 0,
        [Parameter(ParameterSetName = 'Raw')]$Headers,
        [Parameter(ParameterSetName = 'Raw')][string]$Message = '',
        [Parameter(ParameterSetName = 'Record', Mandatory = $true)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    if ($PSCmdlet.ParameterSetName -eq 'Record') {
        $code = 0; $hdrs = $null; $msg = ''
        if ($ErrorRecord.Exception) { $msg = $ErrorRecord.Exception.Message }
        $resp = $null
        if ($ErrorRecord.Exception -is [System.Net.WebException]) { $resp = $ErrorRecord.Exception.Response }
        if ($resp) {
            try { $code = [int]$resp.StatusCode } catch { $code = 0 }
            try { $hdrs = $resp.Headers } catch { $hdrs = $null }
        }
        return (Get-GenAIGatewayErrorHint -StatusCode $code -Headers $hdrs -Message $msg)
    }

    $retryAfter = 0
    if ($Headers) {
        $raw = $null
        try { $raw = $Headers['Retry-After'] } catch { $raw = $null }
        $parsed = 0
        if ($raw -and [int]::TryParse([string]$raw, [ref]$parsed) -and $parsed -gt 0) {
            $retryAfter = [Math]::Min(30, $parsed)
        }
    }

    $hint = switch ($StatusCode) {
        400 { 'the gateway rejected the request body (400). The request may use a field STARK does not accept.' }
        401 { 'authentication failed (401). Check GENAI_API_KEY.' }
        403 { 'the API key lacks scope for this model (403).' }
        404 { 'model not found or not enabled (404). Check /models for available ids.' }
        429 { 'rate limited (429). The gateway throttles tokens/requests per window.' }
        502 { 'upstream LLM error (502). The gateway reached the model but it failed.' }
        default { if ([string]::IsNullOrWhiteSpace($Message)) { 'unknown gateway error.' } else { $Message } }
    }

    return @{ Status = $StatusCode; Hint = $hint; RetryAfterSeconds = $retryAfter }
}

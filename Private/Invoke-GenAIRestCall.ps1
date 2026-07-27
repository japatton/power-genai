function Invoke-GenAIRestCall {
    <#
    .SYNOPSIS
        Sends a request to the genai.mil OpenAI-compatible gateway and returns the parsed response.
    .DESCRIPTION
        The single HTTP choke point for all AI calls in PowerGenAI - the target and auth come from the active provider (stark gateway by default; see Get-GenAIProviderRegistry). Serializes the body, and calls
        Invoke-RestMethod. Does NOT swallow errors — a failed call throws the native exception so
        callers can distinguish a real failure from an empty completion.
    .PARAMETER Endpoint
        Gateway path after /v1/ (default 'chat/completions'); use 'models' for the model list.
    .PARAMETER Method
        'Post' (default) or 'Get'.
    .PARAMETER Body
        Raw hashtable payload for POST. Do NOT pre-convert to JSON — this function serializes it.
    .PARAMETER TimeoutSec
        Optional per-call wall-clock bound, in seconds. OPT-IN: 0 (the default) omits the parameter
        entirely, so every existing caller keeps PowerShell 7's unbounded default and this function's
        shared behaviour is unchanged. Only a caller that genuinely cannot wait forever — the
        distillation offer, which must never block `/compact` or an exit on a slow gateway — passes
        one. Deliberately NOT given a non-zero default: a global timeout would silently truncate the
        long /buildfeature and /apply generations that legitimately run for minutes.
    .EXAMPLE
        Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body @{ model=(Get-GenAIDefaultModel); messages=@(@{role='user';content='hi'}) }
    .EXAMPLE
        (Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get').data
    .NOTES
        PowerShell 7.6+. Private (not exported). Each caller is responsible for its own try/catch.
    #>
    param ([string]$Endpoint = "chat/completions", [string]$Method = "Post", [hashtable]$Body, [int]$TimeoutSec = 0)
    $req = Get-GenAIProviderRequest -Endpoint $Endpoint
    $uri = $req.Uri
    $headers = @{ "Authorization" = $req.AuthHeader; "Content-Type" = "application/json" }

    # Splatted rather than passed inline so that at the default of 0 the Invoke-RestMethod call is
    # IDENTICAL to what it was before -TimeoutSec existed: the parameter is absent, not zero. Passing
    # -TimeoutSec 0 explicitly also means "no timeout", but an empty splat leaves no doubt that the
    # shared path is untouched for the callers that did not opt in.
    $bound = @{}
    if ($TimeoutSec -gt 0) { $bound['TimeoutSec'] = $TimeoutSec }

    # No try/catch here on purpose: let Invoke-RestMethod throw the native exception (status
    # code, proxy error, TLS, etc.) so callers can distinguish a real failure from an empty
    # completion. Each caller is responsible for its own try/catch.
    if ($Method -eq "Post") {
        $jsonBody = $Body | ConvertTo-Json -Depth 10
        return Invoke-RestMethod -Uri $uri -Method Post -Headers $headers -Body $jsonBody @bound
    } else {
        return Invoke-RestMethod -Uri $uri -Method Get -Headers $headers @bound
    }
}

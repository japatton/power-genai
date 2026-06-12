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
    .EXAMPLE
        Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body @{ model=(Get-GenAIDefaultModel); messages=@(@{role='user';content='hi'}) }
    .EXAMPLE
        (Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get').data
    .NOTES
        PowerShell 7.6+. Private (not exported). Each caller is responsible for its own try/catch.
    #>
    param ([string]$Endpoint = "chat/completions", [string]$Method = "Post", [hashtable]$Body)
    $req = Get-GenAIProviderRequest -Endpoint $Endpoint
    $uri = $req.Uri
    $headers = @{ "Authorization" = $req.AuthHeader; "Content-Type" = "application/json" }

    # No try/catch here on purpose: let Invoke-RestMethod throw the native exception (status
    # code, proxy error, TLS, etc.) so callers can distinguish a real failure from an empty
    # completion. Each caller is responsible for its own try/catch.
    if ($Method -eq "Post") {
        $jsonBody = $Body | ConvertTo-Json -Depth 10
        return Invoke-RestMethod -Uri $uri -Method Post -Headers $headers -Body $jsonBody
    } else {
        return Invoke-RestMethod -Uri $uri -Method Get -Headers $headers
    }
}

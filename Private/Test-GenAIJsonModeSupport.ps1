function Test-GenAIJsonModeSupport {
    <#
    .SYNOPSIS
        Probes (once per session) whether the gateway honours response_format JSON mode.
    .DESCRIPTION
        The STARK spec does not document response_format, but the gateway forwards bodies to the
        upstream Gemini OpenAI-compatibility layer, which supports it. This sends one tiny probe
        (temperature 0, max_tokens 50) asking for a JSON object with response_format json_object.
        Returns $true only when the call succeeds AND the content parses as JSON. The result is
        cached in $script:genAIJsonModeSupported; -Force re-probes. Any failure -> $false (callers
        fall back to the fence contract), so this can never break a build.
    .PARAMETER Model
        Model id to probe with; defaults to (Get-GenAIDefaultModel).
    .PARAMETER Force
        Ignore the cached result and probe again.
    .EXAMPLE
        if (Test-GenAIJsonModeSupport) { '<json mode>' } else { '<fence mode>' }
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$Model = (Get-GenAIDefaultModel),
        [switch]$Force
    )

    if (-not $Force -and $null -ne $script:genAIJsonModeSupported) {
        return [bool]$script:genAIJsonModeSupported
    }

    $supported = $false
    try {
        $body = @{
            model           = $Model
            messages        = @(@{ role = 'user'; content = 'Reply with the JSON object {"ok":true} and nothing else.' })
            response_format = @{ type = 'json_object' }
            temperature     = 0
            max_tokens      = 50
        }
        $resp = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
        $content = $null
        if ($resp -and $resp.choices) { $content = $resp.choices[0].message.content }
        if ($content) {
            $parsed = $content | ConvertFrom-Json
            if ($null -ne $parsed) { $supported = $true }
        }
    } catch {
        Write-Verbose ("JSON-mode probe failed; using fence mode: " + $_.Exception.Message)
        $supported = $false
    }

    $script:genAIJsonModeSupported = $supported
    return $supported
}

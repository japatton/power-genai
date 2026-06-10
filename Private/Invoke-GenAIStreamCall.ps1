function Invoke-GenAIStreamCall {
    <#
    .SYNOPSIS
        Streams a chat completion from the genai.mil gateway, invoking a callback per text chunk.
    .DESCRIPTION
        The streaming counterpart to Invoke-GenAIRestCall. Sends the body with stream=$true to the
        SAME internal gateway (https://api.genai.mil/v1/...), Bearer auth, TLS 1.2, then reads the
        Server-Sent-Events response incrementally via HttpWebRequest. Each line is parsed by
        ConvertFrom-GenAIStreamChunk; the new text from each chunk is passed to -OnChunk (for live
        display) and accumulated. Returns the full accumulated text.

        Errors are NOT swallowed - a transport/parse failure throws so the caller can fall back to the
        buffered Invoke-GenAIRestCall. The HTTP path here is not unit-tested (it needs a live gateway);
        the chunk parsing it relies on IS unit-tested in ConvertFrom-GenAIStreamChunk.
    .PARAMETER Endpoint
        Gateway path after /v1/ (default 'chat/completions').
    .PARAMETER Body
        Raw hashtable payload. A stream=$true copy is sent; the caller's hashtable is not mutated.
    .PARAMETER OnChunk
        Scriptblock invoked as & $OnChunk $text for each non-empty text delta (e.g. to Write-Host it).
    .PARAMETER IncludeUsage
        Request a final usage chunk (stream_options.include_usage). When seen, the usage object is
        stashed in $script:genAILastUsage for the caller to display. Opt-in: some gateways reject the
        field, so it is omitted by default and the buffered fallback still provides usage.
    .NOTES
        Windows PowerShell 5.1. Private (not exported). IL5: internal gateway only, same as Invoke-GenAIRestCall.
    #>
    [CmdletBinding()]
    param(
        [string]$Endpoint = 'chat/completions',
        [hashtable]$Body,
        [scriptblock]$OnChunk,
        [switch]$IncludeUsage
    )

    $apiKey = $env:GENAI_API_KEY
    if (-not $apiKey) { $apiKey = $env:GEMINI_API_KEY }
    if (-not $apiKey) { throw "Set GENAI_API_KEY (or legacy GEMINI_API_KEY) environment variable." }

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    # Copy the body and enable streaming without mutating the caller's hashtable.
    $streamBody = @{} + $Body
    $streamBody.stream = $true
    # Opt-in: ask for a final usage chunk. Kept off by default so an unknown field can't break the
    # stream; the buffered fallback still yields usage if the gateway rejects this.
    if ($IncludeUsage) { $streamBody['stream_options'] = @{ include_usage = $true } }
    $json  = $streamBody | ConvertTo-Json -Depth 10
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)

    $uri = "https://api.genai.mil/v1/$Endpoint"
    $req = [System.Net.HttpWebRequest]::Create($uri)
    $req.Method      = 'POST'
    $req.ContentType = 'application/json'
    $req.Accept      = 'text/event-stream'
    $req.Headers.Add('Authorization', "Bearer $apiKey")
    $req.ContentLength = $bytes.Length

    $reqStream = $req.GetRequestStream()
    try { $reqStream.Write($bytes, 0, $bytes.Length) } finally { $reqStream.Dispose() }

    $sb = New-Object System.Text.StringBuilder
    $resp = $null; $respStream = $null; $reader = $null
    try {
        $resp       = $req.GetResponse()
        $respStream = $resp.GetResponseStream()
        $reader     = New-Object System.IO.StreamReader($respStream)

        while (-not $reader.EndOfStream) {
            $line  = $reader.ReadLine()
            $chunk = ConvertFrom-GenAIStreamChunk -Line $line
            if ($null -ne $chunk.Usage) { $script:genAILastUsage = $chunk.Usage }
            if ($chunk.Done) { break }
            if ($chunk.Text) {
                [void]$sb.Append($chunk.Text)
                if ($OnChunk) { & $OnChunk $chunk.Text }
            }
        }
    } finally {
        if ($reader)     { $reader.Dispose() }
        if ($respStream) { $respStream.Dispose() }
        if ($resp)       { $resp.Close() }
    }

    return $sb.ToString()
}

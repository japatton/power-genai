function Invoke-GenAIStreamCall {
    <#
    .SYNOPSIS
        Streams a chat completion from the genai.mil gateway, invoking a callback per text chunk.
    .DESCRIPTION
        The streaming counterpart to Invoke-GenAIRestCall. Sends the body with stream=$true to the
        SAME internal gateway (https://api.genai.mil/v1/...), Bearer auth, then reads the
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
    .PARAMETER ShouldStop
        Optional cooperative-cancellation probe. When supplied, the blocking read is polled in 100ms
        slices and & $ShouldStop runs between slices; a truthy result aborts the in-flight
        HttpWebRequest, keeps the text accumulated so far, and signals the interrupt as DATA via
        $script:genAIStreamInterrupted (mirroring the $script:genAILastUsage side channel) - never as an
        exception, so the caller's stream catch is not tripped into a false buffered fallback. Default
        $null = today's behavior, byte-identical.
    .NOTES
        PowerShell 7.6+. Private (not exported). IL5: internal gateway only, same as Invoke-GenAIRestCall.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'ShouldStop', Justification = 'ShouldStop IS used - probed inside the $tryStop scriptblock shared by the outer per-line check and the inner 100ms poll; the analyzer does not trace usage into that nested closure.')]
    [CmdletBinding()]
    param(
        [string]$Endpoint = 'chat/completions',
        [hashtable]$Body,
        [scriptblock]$OnChunk,
        [switch]$IncludeUsage,
        [scriptblock]$ShouldStop = $null
    )

    # Interrupt is DATA, not an exception: reset the side channel FIRST (mirrors $script:genAILastUsage)
    # so no throw path - provider resolve, request write, or stream - can precede the reset and leak a
    # stale $true from a prior turn; it is set $true only on a cooperative ShouldStop abort.
    $script:genAIStreamInterrupted = $false
    $interrupted = $false

    $provReq = Get-GenAIProviderRequest -Endpoint $Endpoint

    # Copy the body and enable streaming without mutating the caller's hashtable.
    $streamBody = @{} + $Body
    $streamBody.stream = $true
    # Opt-in: ask for a final usage chunk. Kept off by default so an unknown field can't break the
    # stream; the buffered fallback still yields usage if the gateway rejects this.
    if ($IncludeUsage) { $streamBody['stream_options'] = @{ include_usage = $true } }
    $json  = $streamBody | ConvertTo-Json -Depth 10
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)

    $uri = $provReq.Uri
    $req = [System.Net.HttpWebRequest]::Create($uri)
    $req.Method      = 'POST'
    $req.ContentType = 'application/json'
    $req.Accept      = 'text/event-stream'
    $req.Headers.Add('Authorization', $provReq.AuthHeader)
    $req.ContentLength = $bytes.Length

    $reqStream = $req.GetRequestStream()
    try { $reqStream.Write($bytes, 0, $bytes.Length) } finally { $reqStream.Dispose() }

    $sb = New-Object System.Text.StringBuilder
    $resp = $null; $respStream = $null; $reader = $null
    try {
        $resp       = $req.GetResponse()
        $respStream = $resp.GetResponseStream()
        $reader     = New-Object System.IO.StreamReader($respStream)

        # Cooperative-cancellation probe, defined ONCE so the per-iteration check and the inner
        # 100ms-slice check share identical abort mechanics (no divergent duplication). Returns $true
        # when Esc was seen and it aborted the in-flight request; the caller sets $interrupted + breaks.
        $tryStop = {
            if ($ShouldStop -and (& $ShouldStop)) {
                try { $req.Abort() } catch { Write-Verbose 'stream abort' }
                return $true
            }
            return $false
        }

        while ($true) {
            # One probe per OUTER iteration bounds Esc latency to a single line even under gap-free
            # sub-100ms flow (where Wait(100) returns immediately and the inner poll body never runs).
            # Aborting here breaks before the next ReadLineAsync, so there is no faulted task to swallow.
            if (& $tryStop) { $interrupted = $true; break }
            # Null-driven cooperative-cancellation read: no EndOfStream gate (EndOfStream is itself a
            # synchronous blocking read during a stall, which would park the thread past the ShouldStop
            # poll). ReadLineAsync yields the same line sequence as ReadLine and returns $null at true
            # EOF - that null break is the loop's EOF exit. With -ShouldStop null each Wait(100) slice
            # just blocks until the line arrives (byte-identical, one task per line); with a probe
            # supplied Esc is noticed within ~100ms even mid-stall. To stop, abort the request (which
            # faults the parked read), swallow the faulted task, and break with the partial kept.
            $lineTask = $reader.ReadLineAsync()
            while (-not $lineTask.Wait(100)) {
                if (& $tryStop) { $interrupted = $true; break }
            }
            if ($interrupted) {
                try { [void]$lineTask.Wait(100) } catch { Write-Verbose 'stream read faulted after abort' }
                break
            }
            $line = $lineTask.Result
            # True EOF only: empty SSE separator lines are real lines and must keep looping.
            if ($null -eq $line) { break }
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

    $script:genAIStreamInterrupted = $interrupted
    return $sb.ToString()
}

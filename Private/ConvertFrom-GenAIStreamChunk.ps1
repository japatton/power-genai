function ConvertFrom-GenAIStreamChunk {
    <#
    .SYNOPSIS
        Parses one Server-Sent-Events line from a streaming gateway response.
    .DESCRIPTION
        Pure helper for Invoke-GenAIStreamCall. Given a single SSE line, returns a hashtable
        @{ Done = <bool>; Text = <string> }:
          - a 'data: {json}' line with choices[0].delta.content -> Done=$false, Text=<delta>
          - 'data: [DONE]'                                      -> Done=$true,  Text=''
          - blank lines, ':' keep-alive comments, non-data lines -> Done=$false, Text=''
          - malformed JSON or a delta without content            -> Done=$false, Text='' (never throws)
    .PARAMETER Line
        One raw line from the event stream.
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Targets the OpenAI-style delta schema.
    #>
    [CmdletBinding()]
    param([string]$Line)

    $result = @{ Done = $false; Text = ''; Usage = $null }
    if ([string]::IsNullOrWhiteSpace($Line)) { return $result }

    $trimmed = $Line.Trim()
    if (-not $trimmed.StartsWith('data:')) { return $result }   # ':' comments / keep-alives

    $payload = $trimmed.Substring(5).Trim()
    if ($payload -eq '[DONE]') { $result.Done = $true; return $result }

    try {
        $obj = $payload | ConvertFrom-Json
        $delta = $obj.choices[0].delta.content
        if ($null -ne $delta) { $result.Text = [string]$delta }
        # The final chunk (when stream_options.include_usage was requested) carries usage and no delta.
        if ($null -ne $obj.usage) { $result.Usage = $obj.usage }
    } catch {
        # Malformed/partial chunk - leave Text empty rather than throwing mid-stream.
        Write-Verbose ("Skipping unparseable stream chunk: " + $_.Exception.Message)
    }

    return $result
}

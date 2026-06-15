function ConvertFrom-GenAIClaudeStreamLine {
    <#
    .SYNOPSIS
        Parses one claude -p --output-format stream-json line into a uniform event.
    .DESCRIPTION
        Mirrors ConvertFrom-GenAIStreamChunk (the HTTP SSE parser). Returns
        @{ Text; Done; SessionId; Usage; IsError } and NEVER throws:
          - stream_event/content_block_delta/text_delta -> Text = the delta text
          - result -> Done=$true, SessionId, Usage (input_tokens->prompt_tokens,
            output_tokens->completion_tokens, total=sum) when present, IsError=[bool]is_error
          - system/init, assistant snapshots, blank, malformed JSON -> defaults (Text='', Done=$false)
    .PARAMETER Line
        One raw stream-json line.
    .EXAMPLE
        $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Line)

    $result = @{ Text = ''; Done = $false; SessionId = $null; Usage = $null; IsError = $false }
    if ([string]::IsNullOrWhiteSpace($Line)) { return $result }

    $obj = $null
    try { $obj = $Line | ConvertFrom-Json } catch { return $result }
    if ($null -eq $obj) { return $result }

    $type = [string]$obj.type
    if ($type -eq 'stream_event') {
        $ev = $obj.event
        if ($ev -and [string]$ev.type -eq 'content_block_delta' -and $ev.delta -and [string]$ev.delta.type -eq 'text_delta') {
            $result.Text = [string]$ev.delta.text
        }
        return $result
    }
    if ($type -eq 'result') {
        $result.Done = $true
        if ($obj.session_id) { $result.SessionId = [string]$obj.session_id }
        $result.IsError = [bool]$obj.is_error
        if ($obj.usage) {
            $pt = [int]$obj.usage.input_tokens
            $ct = [int]$obj.usage.output_tokens
            $result.Usage = @{ prompt_tokens = $pt; completion_tokens = $ct; total_tokens = ($pt + $ct) }
        }
        return $result
    }
    return $result
}

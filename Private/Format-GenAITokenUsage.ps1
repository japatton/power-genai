function Format-GenAITokenUsage {
    <#
    .SYNOPSIS
        Formats a gateway 'usage' object into a one-line token summary.
    .DESCRIPTION
        Pure helper. Accepts the usage object from a chat response (hashtable or PSCustomObject with
        prompt_tokens / completion_tokens / total_tokens) and returns a compact display string, e.g.
        "[tokens] prompt=120  completion=58  total=178". Returns '' when usage is null or has no
        recognized fields, so the caller can print it unconditionally.
    .PARAMETER Usage
        The usage object (from $response.usage or a streaming usage chunk).
    .EXAMPLE
        Format-GenAITokenUsage -Usage $response.usage
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Pure: same input -> same string.
    #>
    [CmdletBinding()]
    param($Usage)

    if ($null -eq $Usage) { return '' }

    $parts = @()
    if ($null -ne $Usage.prompt_tokens)     { $parts += ('prompt=' + $Usage.prompt_tokens) }
    if ($null -ne $Usage.completion_tokens) { $parts += ('completion=' + $Usage.completion_tokens) }
    if ($null -ne $Usage.total_tokens)      { $parts += ('total=' + $Usage.total_tokens) }

    if ($parts.Count -eq 0) { return '' }
    return ('[tokens] ' + ($parts -join '  '))
}

function Format-GenAIMemoryIndex {
    <#
    .SYNOPSIS
        Renders the memory index block that rides into the standing system prompt.
    .DESCRIPTION
        Pure helper (no I/O). One line per memory - "- <name> (<type>): <description>" - under a
        short header that tells the model this is an INDEX (bodies are not included), so it asks
        rather than inventing detail. Hard-capped at -MaxChars (default 8000, mirroring the
        16000-char POWERGENAI.md cap in Import-GenAIProjectContext) because this text is paid for
        on EVERY turn; when the cap trims the list it says how many were omitted rather than
        silently truncating.
    .PARAMETER Memories
        Memory records (Name, Description, Type, Scope) - typically Get-GenAIMemoryList output.
    .PARAMETER MaxChars
        Hard cap for the rendered block (default 8000).
    .EXAMPLE
        Format-GenAIMemoryIndex -Memories (Get-GenAIMemoryList)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [int]$MaxChars = 8000
    )

    $items = @($Memories | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    if ($items.Count -eq 0) { return '' }

    $header = @(
        'KNOWN FACTS (memory index - names and summaries only, not full bodies).'
        'Use these when relevant; if you need a fact''s detail, say which one you need.'
    ) -join "`n"

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append($header)
    $shown = 0
    foreach ($m in $items) {
        $desc = [string]$m.Description
        $line = if ([string]::IsNullOrWhiteSpace($desc)) {
            "`n- $([string]$m.Name) ($([string]$m.Type))"
        } else {
            "`n- $([string]$m.Name) ($([string]$m.Type)): $desc"
        }
        if (($sb.Length + $line.Length) -gt $MaxChars) { break }
        [void]$sb.Append($line)
        $shown++
    }
    if ($shown -lt $items.Count) {
        [void]$sb.Append("`n- ... $($items.Count - $shown) more not shown (index cap reached; prune with /memory rm)")
    }
    return $sb.ToString()
}

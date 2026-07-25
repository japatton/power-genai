function ConvertTo-GenAIMemoryFile {
    <#
    .SYNOPSIS
        Renders a memory record hashtable back into memory-file markdown text.
    .DESCRIPTION
        Pure helper (no I/O). Emits a '---' fenced frontmatter block (name, description, type,
        triggers as a comma-separated list, source, created, updated) followed by a blank line and
        the trimmed body. Round-trips exactly with ConvertFrom-GenAIMemoryFile, which is the
        contract the store's read-modify-write path depends on.
    .PARAMETER Memory
        @{ Name; Description; Type; Triggers; Source; Created; Updated; Body }.
    .EXAMPLE
        ConvertTo-GenAIMemoryFile -Memory $m | Set-Content -LiteralPath $p -Encoding UTF8
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][hashtable]$Memory)

    $triggers = (@($Memory.Triggers) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ', '
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('---')
    [void]$sb.AppendLine("name: $([string]$Memory.Name)")
    [void]$sb.AppendLine("description: $([string]$Memory.Description)")
    [void]$sb.AppendLine("type: $([string]$Memory.Type)")
    [void]$sb.AppendLine("triggers: $triggers")
    [void]$sb.AppendLine("source: $([string]$Memory.Source)")
    [void]$sb.AppendLine("created: $([string]$Memory.Created)")
    [void]$sb.AppendLine("updated: $([string]$Memory.Updated)")
    [void]$sb.AppendLine('---')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(([string]$Memory.Body).Trim())
    return $sb.ToString()
}

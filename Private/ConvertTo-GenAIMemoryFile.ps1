function ConvertTo-GenAIMemoryFile {
    <#
    .SYNOPSIS
        Renders a memory record hashtable back into memory-file markdown text.
    .DESCRIPTION
        Pure helper (no I/O). Emits a '---' fenced frontmatter block (name, description, type,
        triggers as a comma-separated list, source, created, updated) followed by a blank line and
        the trimmed body. Round-trips exactly with ConvertFrom-GenAIMemoryFile, which is the
        contract the store's read-modify-write path depends on.

        Frontmatter is one scalar per line, so an embedded newline in name/description/triggers would
        break out of its own field and be re-parsed as a sibling key - or as the '---' terminator.
        Those three are flattened ([\r\n]+ -> space) before emission. Unreachable from /remember
        (single-line human input), but Sub-project C writes MODEL-authored descriptions and triggers,
        and 'source:' is currently protected from injection only by being emitted AFTER 'description:'
        - an ordering accident, not a defense. Flatten here so that sub-project cannot inherit it.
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

    # One frontmatter scalar per line: collapse any embedded newline so a value can never forge a
    # sibling key (source:) or the closing '---'.
    $flat = { param($v) (([string]$v) -replace '[\r\n]+', ' ').Trim() }
    $triggers = (@($Memory.Triggers) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { & $flat $_ }) -join ', '
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('---')
    [void]$sb.AppendLine("name: $(& $flat $Memory.Name)")
    [void]$sb.AppendLine("description: $(& $flat $Memory.Description)")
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

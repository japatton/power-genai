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

        Output is always LF-terminated ("`n"), regardless of platform - lines are built with
        StringBuilder.Append() and an explicit "`n", never AppendLine(), because AppendLine() emits
        [Environment]::NewLine (CRLF on Windows). Memory files are version-controlled (Sub-project D
        git-inits the memory directory for history/undo), so platform-dependent line endings would
        produce spurious whole-file diffs whenever a user moves between machines. Deterministic
        output is also simpler to test. ConvertFrom-GenAIMemoryFile still normalizes CRLF -> LF on
        read, so a hand-edited CRLF file keeps working.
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
    # Explicit "`n" appends (never AppendLine, which emits [Environment]::NewLine) so the rendered
    # text is byte-identical LF-terminated output on Windows, macOS, and Linux.
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("---`n")
    [void]$sb.Append("name: $(& $flat $Memory.Name)`n")
    [void]$sb.Append("description: $(& $flat $Memory.Description)`n")
    [void]$sb.Append("type: $([string]$Memory.Type)`n")
    [void]$sb.Append("triggers: $triggers`n")
    [void]$sb.Append("source: $([string]$Memory.Source)`n")
    [void]$sb.Append("created: $([string]$Memory.Created)`n")
    [void]$sb.Append("updated: $([string]$Memory.Updated)`n")
    [void]$sb.Append("---`n")
    [void]$sb.Append("`n")
    [void]$sb.Append(([string]$Memory.Body).Trim())
    [void]$sb.Append("`n")
    return $sb.ToString()
}

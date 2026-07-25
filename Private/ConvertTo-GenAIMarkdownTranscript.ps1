function ConvertTo-GenAIMarkdownTranscript {
    <#
    .SYNOPSIS
        Formats a conversation as a human-readable Markdown transcript. Pure.
    .DESCRIPTION
        YAML frontmatter (exported/provider/model/turns) then '## User' / '## Assistant' /
        '## System' sections in message order. For documentation, tickets, and evidence -
        sessions are the machine-resumable store.
    .PARAMETER Messages
        The history array (@{ role; content }).
    .PARAMETER Model
        Model id for the frontmatter.
    .PARAMETER Provider
        Provider name for the frontmatter.
    .PARAMETER Exported
        Timestamp string; defaults to now (parameterized so tests can pin it).
    .EXAMPLE
        ConvertTo-GenAIMarkdownTranscript -Messages $script:genAIChatHistory -Model 'm' -Provider 'stark'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure given its inputs.

        Output is always LF-terminated ("`n"), regardless of platform - lines are built with
        StringBuilder.Append() and an explicit "`n", never AppendLine(), because AppendLine() emits
        [Environment]::NewLine (CRLF on Windows). This text is written to disk by /export
        (Export-GenAIConversation), and exported transcripts are meant to be diffable/portable
        evidence (docs, tickets) - platform-dependent line endings would produce spurious diffs and
        inconsistent byte content depending on which OS ran the export.
    #>
    [CmdletBinding()]
    param(
        $Messages = @(),
        [string]$Model = '',
        [string]$Provider = '',
        [string]$Exported = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    )

    # Explicit "`n" appends (never AppendLine, which emits [Environment]::NewLine) so the rendered
    # text is byte-identical LF-terminated output on Windows, macOS, and Linux.
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("---`n")
    [void]$sb.Append("exported: $Exported`n")
    [void]$sb.Append("model: $Model`n")
    [void]$sb.Append("provider: $Provider`n")
    [void]$sb.Append("turns: $(@($Messages).Count)`n")
    [void]$sb.Append("---`n")
    foreach ($m in @($Messages)) {
        $heading = switch ([string]$m.role) {
            'user' { '## User' }
            'assistant' { '## Assistant' }
            default { '## System' }
        }
        [void]$sb.Append("`n")
        [void]$sb.Append("$heading`n")
        [void]$sb.Append("`n")
        [void]$sb.Append("$([string]$m.content)`n")
    }
    return $sb.ToString()
}

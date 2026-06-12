function ConvertTo-GenAIMarkdownTranscript {
    <#
    .SYNOPSIS
        Formats a conversation as a human-readable Markdown transcript. Pure.
    .DESCRIPTION
        YAML frontmatter (exported/provider/model/turns) then '## User' / '## Assistant' /
        '## System' sections in message order. For documentation, tickets, and evidence -
        /save remains the machine-resumable format.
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
    #>
    [CmdletBinding()]
    param(
        $Messages = @(),
        [string]$Model = '',
        [string]$Provider = '',
        [string]$Exported = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    )

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('---')
    [void]$sb.AppendLine("exported: $Exported")
    [void]$sb.AppendLine("model: $Model")
    [void]$sb.AppendLine("provider: $Provider")
    [void]$sb.AppendLine("turns: $(@($Messages).Count)")
    [void]$sb.AppendLine('---')
    foreach ($m in @($Messages)) {
        $heading = switch ([string]$m.role) {
            'user' { '## User' }
            'assistant' { '## Assistant' }
            default { '## System' }
        }
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine($heading)
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine([string]$m.content)
    }
    return $sb.ToString()
}

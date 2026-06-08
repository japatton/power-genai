function Format-AIResponse {
    <#
    .SYNOPSIS
        Writes AI text to the console with light markdown-aware coloring.
    .DESCRIPTION
        Splits the text into lines (handling CRLF or LF) and colorizes each via Get-GenAILineColor:
        fenced code blocks in cyan, headings (#) in yellow, bold (**...**) lines in white, everything
        else in gray. Display only - it returns nothing.
    .PARAMETER Text
        The raw assistant text to render.
    .EXAMPLE
        Format-AIResponse -Text $response.choices[0].message.content
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Per-line color logic lives in Get-GenAILineColor.
    #>
    param ([string]$Text)
    $lines = $Text -split "`r?`n"
    $inCodeBlock = $false
    foreach ($line in $lines) {
        $c = Get-GenAILineColor -Line $line -InCodeBlock $inCodeBlock
        Write-Host $line -ForegroundColor $c.Color
        $inCodeBlock = $c.InCodeBlock
    }
    Write-Host ""
}

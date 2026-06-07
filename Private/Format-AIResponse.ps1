function Format-AIResponse {
    <#
    .SYNOPSIS
        Writes AI text to the console with light markdown-aware coloring.
    .DESCRIPTION
        Splits the text into lines (handling CRLF or LF) and colorizes them: fenced code blocks in
        cyan, headings (#) in yellow, bold (**...**) lines in white, everything else in gray.
        Display only — it returns nothing.
    .PARAMETER Text
        The raw assistant text to render.
    .EXAMPLE
        Format-AIResponse -Text $response.choices[0].message.content
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    param ([string]$Text)
    $lines = $Text -split "`r?`n"
    $inCodeBlock = $false
    
    $tick3 = [char]96 + [char]96 + [char]96
    $hashChar = [char]35
    $slash = [char]92; $star = [char]42
    $boldRegex = "$slash$star$slash$star.*?$slash$star$slash$star"

    foreach ($line in $lines) {
        if ($line.StartsWith($tick3)) {
            $inCodeBlock = -not $inCodeBlock
            Write-Host $line -ForegroundColor DarkGray
            continue
        }
        if ($inCodeBlock) { Write-Host $line -ForegroundColor Cyan }
        elseif ($line.StartsWith($hashChar)) { Write-Host $line -ForegroundColor Yellow }
        elseif ($line -match $boldRegex) { Write-Host $line -ForegroundColor White }
        else { Write-Host $line -ForegroundColor Gray }
    }
    Write-Host ""
}

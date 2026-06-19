function Format-AIResponse {
    <#
    .SYNOPSIS
        Writes AI text to the console with light markdown-aware coloring.
    .DESCRIPTION
        Delegates to ConvertTo-GenAIStreamLine (the shared segment/table formatter) for DRY
        rendering. Segmented lines (those with inline spans such as inline code) are written
        segment-by-segment via Write-Host -NoNewline so each span gets its own color; markdown
        tables are rendered as bordered Unicode/ASCII blocks. Plain lines are written in a single
        Write-Host call. Display only - it returns nothing.
    .PARAMETER Text
        The raw assistant text to render.
    .EXAMPLE
        Format-AIResponse -Text $response.choices[0].message.content
    .NOTES
        PowerShell 7.6+. Private (not exported). Segment/table logic lives in ConvertTo-GenAIStreamLine.
    #>
    param ([string]$Text)
    $r = ConvertTo-GenAIStreamLine -State $null -Text ($Text + "`n")
    $end = ConvertTo-GenAIStreamLine -State $r.State -Flush
    $allLines = @($r.Lines) + @($end.Lines)
    foreach ($line in $allLines) {
        if ($line.Segments) {
            foreach ($seg in @($line.Segments)) { Write-Host -NoNewline ([string]$seg.Text) -ForegroundColor ([string]$seg.Color) }
            Write-Host ''
        } else {
            Write-Host ([string]$line.Text) -ForegroundColor ([string]$line.Color)
        }
    }
    Write-Host ''
}

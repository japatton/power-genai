function Format-AIResponse {
    <#
    .SYNOPSIS
        Writes AI text to the console with light markdown-aware coloring.
    .DESCRIPTION
        Delegates to ConvertTo-GenAIStreamLine (the shared segment/table formatter) for DRY
        rendering. Segmented lines (those with inline spans such as inline code) are written
        segment-by-segment via Write-Host -NoNewline so each span gets its own color; markdown
        tables are rendered as bordered Unicode/ASCII blocks. Plain lines are written in a single
        Write-Host call. Each segment/line color is a semantic role token that this function resolves
        to a ConsoleColor via the active theme (Get-GenAIThemeConsoleColor, falling back to the default
        theme). Display only - it returns nothing.
    .PARAMETER Text
        The raw assistant text to render.
    .EXAMPLE
        Format-AIResponse -Text $response.choices[0].message.content
    .NOTES
        PowerShell 7.6+. Private (not exported). Segment/table logic lives in ConvertTo-GenAIStreamLine.
    #>
    param ([string]$Text)
    $theme = if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }
    $r = ConvertTo-GenAIStreamLine -State $null -Text ($Text + "`n")
    $end = ConvertTo-GenAIStreamLine -State $r.State -Flush
    foreach ($line in (@($r.Lines) + @($end.Lines))) {
        if ($line.Segments) {
            foreach ($seg in @($line.Segments)) {
                Write-Host -NoNewline ([string]$seg.Text) -ForegroundColor (Get-GenAIThemeConsoleColor -Theme $theme -Role ([string]$seg.Color))
            }
            Write-Host ''
        } else {
            Write-Host ([string]$line.Text) -ForegroundColor (Get-GenAIThemeConsoleColor -Theme $theme -Role ([string]$line.Color))
        }
    }
    Write-Host ''
}

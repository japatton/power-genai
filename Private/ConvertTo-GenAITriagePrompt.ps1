function ConvertTo-GenAITriagePrompt {
    <#
    .SYNOPSIS
        Builds an AI triage prompt from collected rows: formats, redacts, and caps the data.
    .DESCRIPTION
        Formats Rows as a text table, redacts secrets via Protect-GenAISensitiveText, caps the result
        to MaxChars (appending a notice so the model knows the list was cut, keeping us under the
        context window), and wraps it with Title and Instruction. Pure; returns the prompt string.
        Shared by the /triage-* commands.
    .PARAMETER Title
        Short label for the data block (e.g. 'Running processes').
    .PARAMETER Instruction
        What the AI should do with the data.
    .PARAMETER Rows
        The collected objects to analyze.
    .PARAMETER MaxChars
        Maximum characters of data to include (default 12000).
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$Title,
        [string]$Instruction,
        [object[]]$Rows = @(),
        [int]$MaxChars = 12000
    )

    if ($Rows -and $Rows.Count -gt 0) {
        $table = ($Rows | Format-Table -AutoSize | Out-String).Trim()
    } else {
        $table = '(no items found)'
    }

    $table = Protect-GenAISensitiveText -Text $table

    if ($table.Length -gt $MaxChars) {
        $table = $table.Substring(0, $MaxChars) + "`n... [truncated; list was longer than $MaxChars chars]"
    }

    return @"
$Instruction

--- $Title ---
$table
--- end $Title ---
"@
}

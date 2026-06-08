function ConvertTo-GenAITextPrompt {
    <#
    .SYNOPSIS
        Wraps a raw text body in an AI prompt, redacting secrets and capping length.
    .DESCRIPTION
        The free-text counterpart to ConvertTo-GenAITriagePrompt (which formats object rows). Runs
        Protect-GenAISensitiveText over Body, caps it to MaxChars (keeping the head by default, or the
        tail with -KeepTail, e.g. for log files where the recent end matters), and prepends Instruction.
        Pure; returns the prompt string. Used by /explain-error and /summarize-log.
    .PARAMETER Instruction
        What the AI should do with the body.
    .PARAMETER Body
        The raw text (an error, a log tail, etc.).
    .PARAMETER MaxChars
        Maximum characters of body to include (default 12000).
    .PARAMETER KeepTail
        Keep the last MaxChars instead of the first (useful for logs).
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$Instruction,
        [string]$Body = '',
        [int]$MaxChars = 12000,
        [switch]$KeepTail
    )

    $Body = Protect-GenAISensitiveText -Text $Body

    if ($Body.Length -gt $MaxChars) {
        if ($KeepTail) {
            $Body = "... [earlier content truncated]`n" + $Body.Substring($Body.Length - $MaxChars)
        } else {
            $Body = $Body.Substring(0, $MaxChars) + "`n... [truncated]"
        }
    }

    return @"
$Instruction

$Body
"@
}

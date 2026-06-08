function Get-GenAILogSummary {
    <#
    .SYNOPSIS
        Reads the tail of a log file and builds an AI summary prompt (the /summarize-log command).
    .DESCRIPTION
        Reads the last ~400 lines of the given log file, redacts secrets, caps the size (keeping the
        recent tail), and returns a prompt asking the AI to summarize errors/warnings/anomalies. As a
        'Prompt' command the REPL streams the summary.
    .PARAMETER CommandInput
        Path to the log file to summarize.
    .EXAMPLE
        /summarize-log C:\Logs\app.log
    .NOTES
        Windows PowerShell 5.1. Registered as /summarize-log (Type 'Prompt'). Read-only.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $path = "$CommandInput".Trim()
    if ([string]::IsNullOrWhiteSpace($path)) {
        return 'The user ran /summarize-log with no file. Explain the usage: "/summarize-log <path-to-log-file>".'
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return "The user asked to summarize a log at '$path', but no such file exists. Tell them to provide a valid log file path."
    }

    $lines = Get-Content -LiteralPath $path -Tail 400 -ErrorAction SilentlyContinue
    $body  = ($lines -join "`n")

    $instruction = 'You are a log-analysis assistant. Summarize this log tail: the main errors and warnings, recurring patterns, and any anomalies or signs of trouble. Be concise and prioritize actionable findings.'
    return ConvertTo-GenAITextPrompt -Instruction $instruction -Body $body -MaxChars 12000 -KeepTail
}

Register-GenAISlashCommand -Name 'summarize-log' -Description 'Summarize the tail of a log file with the AI (e.g. /summarize-log C:\path\app.log)' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAILogSummary -CommandInput $CommandInput
}

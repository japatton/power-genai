function Get-GenAICodeReview {
    <#
    .SYNOPSIS
        Builds an AI prompt asking for a review of a local file (the /review command).
    .DESCRIPTION
        Reads the file and returns a prompt string; it does NOT call the gateway itself. As a
        'Prompt'-type command, the dispatcher sends the returned string to the AI as the next turn.
    .PARAMETER FilePath
        Path to the file to review.
    .EXAMPLE
        Get-GenAICodeReview -FilePath .\Public\Start-GenAIChat.ps1
    .NOTES
        Windows PowerShell 5.1. Registered as the /review slash command (Type 'Prompt').
    #>
    param ([Parameter(Mandatory=$true)][string]$FilePath)
    if (-not (Test-Path $FilePath)) { throw "File not found: $FilePath" }
    $code = Get-Content -Path $FilePath -Raw
    return "Please review the following code for bugs, security vulnerabilities, and provide suggestions for improvement:`n<CODE_START>`n$code`n<CODE_END>"
}

Register-GenAISlashCommand -Name "review" -Description "Review a local file (e.g. /review script.ps1)" -Type "Prompt" -Action {
    param($CommandInput)
    return Get-GenAICodeReview -FilePath $CommandInput
}

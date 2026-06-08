function Get-GenAIErrorExplanation {
    <#
    .SYNOPSIS
        Builds a prompt asking the AI to explain and fix an error (the /explain-error command).
    .DESCRIPTION
        With an argument, explains that error text; with no argument, explains the most recent session
        error ($Error[0], including its position and stack). Returns the prompt (secrets redacted); as a
        'Prompt' command the REPL streams the explanation.
    .PARAMETER CommandInput
        Optional error text. If empty, the last session error is used.
    .EXAMPLE
        /explain-error
    .EXAMPLE
        /explain-error Cannot bind argument to parameter 'Path' because it is null.
    .NOTES
        Windows PowerShell 5.1. Registered as /explain-error (Type 'Prompt').
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $errText = ''
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) {
        $errText = $CommandInput
    } elseif ($global:Error.Count -gt 0) {
        $e = $global:Error[0]
        $errText = @"
$($e.Exception.Message)
$($e.InvocationInfo.PositionMessage)
$($e.ScriptStackTrace)
"@
    }

    if ([string]::IsNullOrWhiteSpace($errText)) {
        return 'The user ran /explain-error but there is no recent session error and no error text was provided. Explain the usage: "/explain-error [error text]" - with no argument it explains the most recent error.'
    }

    $instruction = 'You are a PowerShell expert. Explain this error in plain English - what it means and the most likely causes - then give concrete steps to fix it.'
    return ConvertTo-GenAITextPrompt -Instruction $instruction -Body $errText
}

Register-GenAISlashCommand -Name 'explain-error' -Description 'Explain the last error (or pasted error text) and how to fix it' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAIErrorExplanation -CommandInput $CommandInput
}

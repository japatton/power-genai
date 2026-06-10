function Get-GenAIRetryPrompt {
    <#
    .SYNOPSIS
        Regenerates the reply to your most recent message (the /retry command).
    .DESCRIPTION
        Finds the last user turn in $script:genAIChatHistory, trims history back to just before it,
        and returns that user message so the dispatcher re-sends it for a fresh reply (replacing the
        previous answer). As a 'Prompt' command it returns the message text; if there is nothing to
        retry it prints a notice and returns '' so the dispatcher skips the gateway call.
    .PARAMETER CommandInput
        Unused (accepts the slash-command argument for signature compatibility).
    .EXAMPLE
        /retry
    .NOTES
        Windows PowerShell 5.1. Registered as /retry (Type 'Prompt').
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'CommandInput', Justification = '/retry takes no argument; the parameter is kept for slash-command signature compatibility.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $h = @($script:genAIChatHistory)
    $lastUser = -1
    for ($i = $h.Count - 1; $i -ge 0; $i--) {
        if ([string]$h[$i].role -eq 'user') { $lastUser = $i; break }
    }

    if ($lastUser -lt 0) {
        Write-Host "`n• Nothing to retry yet - send a message first.`n" -ForegroundColor Yellow
        return ''
    }

    $content = [string]$h[$lastUser].content
    if ($lastUser -eq 0) { $script:genAIChatHistory = @() }
    else { $script:genAIChatHistory = @($h[0..($lastUser - 1)]) }

    Write-Host "`n• Retrying your last message...`n" -ForegroundColor Cyan
    return $content
}

Register-GenAISlashCommand -Name 'retry' -Description 'Regenerate the reply to your last message' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAIRetryPrompt -CommandInput $CommandInput
}

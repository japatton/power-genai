function Set-GenAIModel {
    <#
    .SYNOPSIS
        Shows or switches the active model for the current chat session (the /model command).
    .DESCRIPTION
        With no argument, reports the model the session is currently using. With an argument, sets
        $script:genAIActiveModel so subsequent turns use it (no gateway validation - a bad id surfaces
        as a gateway error on the next turn; use /models to see what is available).
    .PARAMETER CommandInput
        The model id to switch to, or empty to show the current model.
    .EXAMPLE
        Set-GenAIModel -CommandInput 'gemini-3.1-pro-preview'
    .NOTES
        Windows PowerShell 5.1. Registered as the /model slash command. The active model lives in
        $script:genAIActiveModel, seeded by Start-GenAIChat from its -Model parameter.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    if ([string]::IsNullOrWhiteSpace($CommandInput)) {
        $cur = if ($script:genAIActiveModel) { $script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
        Write-Host ("`n• Current model: " + $cur + "`n") -ForegroundColor Cyan
        return
    }

    $script:genAIActiveModel = $CommandInput.Trim()
    Write-Host ("`n• Model switched to: " + $script:genAIActiveModel + "`n") -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name 'model' -Description 'Show or switch the active model (e.g. /model gemini-3.1-pro-preview)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAIModel -CommandInput $CommandInput
}

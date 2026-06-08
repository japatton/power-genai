function Set-GenAIContext {
    <#
    .SYNOPSIS
        Injects a system-role context message into the current conversation (the /context command).
    .DESCRIPTION
        Appends a system turn to $script:genAIChatHistory so subsequent AI replies take the given
        context into account. Persists for the current session until /clear.
    .PARAMETER ContextDescription
        The context/instruction text to remember.
    .EXAMPLE
        Set-GenAIContext -ContextDescription "I am a PowerShell developer working on an IL5 system."
    .NOTES
        Windows PowerShell 5.1. Registered as the /context slash command.
    #>
    param ([Parameter(Mandatory=$true)][string]$ContextDescription)
    if (-not $script:genAIChatHistory) { $script:genAIChatHistory = @() }
    $script:genAIChatHistory += @{ role = "system"; content = "SYSTEM CONTEXT / MEMORY UPDATE: $ContextDescription" }
    Write-Host "`n• Context loaded into memory.`n" -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name "context" -Description "Add context to memory (e.g. /context I am a dev)" -Type "Action" -Action {
    param($CommandInput)
    Set-GenAIContext -ContextDescription $CommandInput
}

function Get-GenAIModels {
    <#
    .SYNOPSIS
        Lists the models available on the genai.mil gateway (the /models command).
    .DESCRIPTION
        Calls the gateway 'models' endpoint and prints id / object / owned_by as a table.
    .EXAMPLE
        Get-GenAIModels
    .NOTES
        PowerShell 7.6+. Registered as the /models slash command.
    #>
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        Write-Host "`nClaude CLI provider: use /model with sonnet, opus, haiku, fable, or a full claude-* id (passed through to the CLI).`n" -ForegroundColor Yellow
        return
    }
    $response = Invoke-GenAIRestCall -Endpoint "models" -Method "Get"
    if ($response.data) {
        Write-Host "`nAvailable Models on GenAI.mil:`n" -ForegroundColor Green
        $response.data | Select-Object id, object, owned_by | Format-Table -AutoSize
    }
}

Register-GenAISlashCommand -Name "models" -Description "List available GenAI.mil models" -Type "Action" -Action {
    Get-GenAIModels
}

function Set-GenAIProvider {
    <#
    .SYNOPSIS
        Shows or switches the active AI backend (the /provider command).
    .DESCRIPTION
        Bare: lists the registry with the active provider marked and each entry's readiness.
        With a name: resolves it (validating required env/CLI), switches, and resets
        per-provider session state (the JSON-mode probe cache and the claude CLI session).
        The default provider is stark - the DoD gateway; ollama/openwebui/claude exist for
        development and testing away from IL5.
    .PARAMETER CommandInput
        Provider name to switch to; empty lists.
    .EXAMPLE
        /provider ollama
    .NOTES
        PowerShell 7.6+. Registered as /provider.
    #>
    [CmdletBinding(SupportsShouldProcess = $false)]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'switches an in-memory session backend; no system state')]
    param([string]$CommandInput)

    $name = ([string]$CommandInput).Trim()
    if ([string]::IsNullOrWhiteSpace($name)) {
        $active = if ($script:genAIProvider) { $script:genAIProvider.Name } else { 'stark' }
        Write-Host "`nProviders (active: $active):" -ForegroundColor Yellow
        $reg = Get-GenAIProviderRegistry
        foreach ($key in ($reg.Keys | Sort-Object)) {
            $mark = if ($key -eq $active) { '*' } else { ' ' }
            Write-Host (" $mark /provider " + $key.PadRight(10) + ' ' + $reg[$key].Description) -ForegroundColor Gray
        }
        Write-Host ""
        return
    }

    try {
        $p = Resolve-GenAIProvider -Name $name
    } catch {
        Write-Host "`n• $($_.Exception.Message)`n" -ForegroundColor Red
        return
    }
    $script:genAIProvider = $p
    $script:genAIClaudeSessionId = $null
    $script:genAIJsonModeSupported = $null
    Write-Host "`n• Provider: $($p.Name). Check /models and /model for a matching model id.`n" -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'provider' -Description 'Show or switch the AI backend (stark/ollama/openwebui/claude)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAIProvider -CommandInput $CommandInput
}

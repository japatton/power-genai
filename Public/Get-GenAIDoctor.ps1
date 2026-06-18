function Get-GenAIDoctor {
    <#
    .SYNOPSIS
        Prints a local diagnostic health check of the PowerGenAI environment (the /doctor command).
    .DESCRIPTION
        A read-only, offline diagnostic. It inspects the running session and reports each check with
        an OK/WARN status: the pwsh version, the active provider, whether a stark API key is present
        (set/unset only - the key value is never printed), the active model, the count of registered
        slash commands and loaded skills, the conversations directory (existence + saved *.json count),
        and the terminal's visual capabilities. It NEVER touches the network and returns nothing to the
        AI - everything goes to the console via Write-Host.
    .PARAMETER CommandInput
        Ignored. Accepted only so the function matches the slash-command Action signature.
    .EXAMPLE
        Get-GenAIDoctor
        Prints the environment health report.
    .EXAMPLE
        /doctor
        The slash-command form, dispatched from the chat REPL.
    .NOTES
        PowerShell 7.6+. Registered as the /doctor slash command (Action type, returns nothing to the
        model). Private helpers used: Get-GenAIDefaultModel, Get-GenAIConversationPath,
        Get-GenAITerminalCapability. No model id is hardcoded - the default comes from
        (Get-GenAIDefaultModel).
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "`nPowerGenAI doctor - environment health check" -ForegroundColor Cyan

    # 1. PowerShell version
    $psv = $PSVersionTable.PSVersion
    $psOk = $psv -ge [version]'7.6'
    $psStatus = if ($psOk) { 'OK' } else { 'WARN' }
    $psColor = if ($psOk) { 'Green' } else { 'Yellow' }
    Write-Host ("  [{0}] PowerShell version: {1} (need >= 7.6)" -f $psStatus, $psv) -ForegroundColor $psColor

    # 2. Active provider
    $providerName = if ($null -ne $script:genAIProvider -and $script:genAIProvider.Name) {
        [string]$script:genAIProvider.Name
    } else {
        'stark (default)'
    }
    Write-Host ("  [--] Active provider: {0}" -f $providerName) -ForegroundColor Gray

    # 3. API key for stark (only relevant when on stark/default) - never print the value
    $keySet = (-not [string]::IsNullOrWhiteSpace($env:GENAI_API_KEY)) -or
              (-not [string]::IsNullOrWhiteSpace($env:GEMINI_API_KEY))
    $isStark = $providerName -eq 'stark (default)' -or $providerName -eq 'stark'
    if ($keySet) {
        Write-Host "  [OK] stark API key: set (GENAI_API_KEY/GEMINI_API_KEY)" -ForegroundColor Green
    } elseif ($isStark) {
        Write-Host "  [WARN] stark API key: unset (set GENAI_API_KEY or GEMINI_API_KEY)" -ForegroundColor Yellow
    } else {
        Write-Host "  [--] stark API key: unset (not required for the active provider)" -ForegroundColor Gray
    }

    # 4. Active model
    $model = if ($script:genAIActiveModel) { $script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    Write-Host ("  [--] Active model: {0}" -f $model) -ForegroundColor Gray

    # 5. Registered slash commands
    $cmdCount = @($script:GenAISlashCommands.Keys).Count
    Write-Host ("  [--] Registered slash commands: {0}" -f $cmdCount) -ForegroundColor Gray

    # 6. Skills loaded (the var may be absent/empty)
    $skillCount = @($script:GenAISkills.Keys).Count
    Write-Host ("  [--] Skills loaded: {0}" -f $skillCount) -ForegroundColor Gray

    # 7. Conversations directory: existence + saved *.json count
    $convDir = Split-Path -Parent (Join-Path (Get-GenAIConversationPath) '_probe.json')
    $convExists = -not [string]::IsNullOrWhiteSpace($convDir) -and (Test-Path -LiteralPath $convDir)
    $convCount = 0
    if ($convExists) {
        $convCount = @(Get-ChildItem -LiteralPath $convDir -Filter '*.json' -File -ErrorAction SilentlyContinue).Count
    }
    if ($convExists) {
        Write-Host ("  [OK] Conversations dir: {0} ({1} saved)" -f $convDir, $convCount) -ForegroundColor Green
    } else {
        Write-Host ("  [WARN] Conversations dir: {0} (missing, 0 saved)" -f $convDir) -ForegroundColor Yellow
    }

    # 8. Terminal capability
    try {
        $caps = Get-GenAITerminalCapability
        Write-Host ("  [--] Terminal: TrueColor={0} Sixel={1} Anim={2}" -f `
                [bool]$caps.TrueColor, [bool]$caps.Sixel, [bool]$caps.Anim) -ForegroundColor DarkGray
    } catch {
        Write-Host "  [--] Terminal: unknown" -ForegroundColor DarkGray
    }

    Write-Host ""
}

Register-GenAISlashCommand -Name 'doctor' -Description 'Print a local environment health check (offline diagnostics)' -Type 'Action' -Action {
    param($CommandInput)
    Get-GenAIDoctor -CommandInput $CommandInput
}

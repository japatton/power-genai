function Invoke-GenAIHotReload {
    <#
    .SYNOPSIS
        Reloads all Private/Public scripts into the session without restarting the chat (the /reload command).
    .DESCRIPTION
        Clears the command registry, re-registers the built-in /clear, then re-creates every Private
        and Public function from disk via [scriptblock]::Create() dot-sourced into the global scope.
        Lets you edit or add features (e.g. via /buildfeature) and pick them up live.
    .EXAMPLE
        Invoke-GenAIHotReload
    .NOTES
        Windows PowerShell 5.1. Registered as the /reload slash command. Paths come from
        (Get-Module PowerGenAI).ModuleBase, which survives reload.
    #>
    $module = Get-Module PowerGenAI
    if (-not $module) {
        Write-Error "PowerGenAI module is not currently loaded in the standard way."
        return
    }
    
    $moduleRoot = $module.ModuleBase
    Write-Host "`n• Hot-reloading CLI modules into GLOBAL Scope..." -ForegroundColor DarkGray
    
    $script:GenAISlashCommands.Clear()
    
    Register-GenAISlashCommand -Name "clear" -Description "Wipe current conversation memory" -Type "Action" -Action {
        $script:genAIChatHistory = @()
        Write-Host "`n• History cleared.`n" -ForegroundColor Yellow
    }

    # Correct way to dot-source dynamically loaded text into the global scope
    $allScripts = @(Get-ChildItem -Path "$moduleRoot\Private\*.ps1"; Get-ChildItem -Path "$moduleRoot\Public\*.ps1")
    
    foreach ($file in $allScripts) {
        $scriptContent = Get-Content -Path $file.FullName -Raw
        $sb = [scriptblock]::Create($scriptContent)
        . $sb
    }

    # Re-discover SKILL.md skill packs (skills are folder-driven, not self-registering Public files).
    $script:GenAISkills = @{}
    Import-GenAISkill -BuiltinPath (Join-Path $moduleRoot 'Skills')

    Write-Host "• Hot-Reload complete! Type /help to see your new commands.`n" -ForegroundColor Green
}

Register-GenAISlashCommand -Name "reload" -Description "Hot-reload all features without exiting the chat" -Type "Action" -Action {
    Invoke-GenAIHotReload
}

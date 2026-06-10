function Show-GenAISkill {
    <#
    .SYNOPSIS
        Lists the loaded AI skills (the /skills command).
    .DESCRIPTION
        Prints the skills discovered from the built-in Skills\ folder and the per-user
        %APPDATA%\PowerGenAI\Skills\ folder, with each skill's invocation name, description, and any
        local-context source. Skills are SKILL.md prompt packs registered as 'Prompt' slash commands;
        run one with /<name> (optionally followed by input). Local only - no gateway call.
    .PARAMETER CommandInput
        Optional skill name to show its full instruction body; otherwise lists all skills.
    .EXAMPLE
        /skills
    .EXAMPLE
        /skills commit-msg
    .NOTES
        Windows PowerShell 5.1. Registered as /skills (Type 'Action').
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    if ($null -eq $script:GenAISkills -or $script:GenAISkills.Count -eq 0) {
        Write-Host "`nNo skills loaded. Add a SKILL.md under the module's Skills\ folder or %APPDATA%\PowerGenAI\Skills\, then /reload.`n" -ForegroundColor Yellow
        return
    }

    $name = ($CommandInput -replace '^/', '').Trim().ToLower()
    if (-not [string]::IsNullOrWhiteSpace($name)) {
        if (-not $script:GenAISkills.ContainsKey($name)) {
            Write-Host "`nUnknown skill: /$name. Type /skills to list them.`n" -ForegroundColor Red
            return
        }
        $s = $script:GenAISkills[$name]
        Write-Host ("`n/" + $name) -ForegroundColor Cyan
        Write-Host ("  " + $s.Description) -ForegroundColor Gray
        if ($s.Context -and $s.Context -ne 'none') { Write-Host ("  context: " + $s.Context) -ForegroundColor DarkGray }
        Write-Host "`n--- instructions ---" -ForegroundColor DarkGray
        Write-Host ([string]$s.Body) -ForegroundColor DarkGray
        Write-Host ''
        return
    }

    Write-Host "`nAvailable skills (invoke with /<name> [input]):" -ForegroundColor Yellow
    foreach ($k in ($script:GenAISkills.Keys | Sort-Object)) {
        $s = $script:GenAISkills[$k]
        $ctx = ''
        if ($s.Context -and $s.Context -ne 'none') { $ctx = "  (context: $($s.Context))" }
        Write-Host ("  /$k".PadRight(18) + ": " + $s.Description + $ctx) -ForegroundColor Gray
    }
    Write-Host "`n  Skills are SKILL.md prompt packs. /skills <name> shows a skill's full instructions.`n" -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name 'skills' -Description 'List available AI skills (SKILL.md prompt packs)' -Type 'Action' -Action {
    param($CommandInput)
    Show-GenAISkill -CommandInput $CommandInput
}

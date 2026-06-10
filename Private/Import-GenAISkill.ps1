function Import-GenAISkill {
    <#
    .SYNOPSIS
        Discovers SKILL.md skill packs and registers each as a /slash 'Prompt' command.
    .DESCRIPTION
        Scans for 'SKILL.md' files (built-in module Skills\ folder + the per-user
        %APPDATA%\PowerGenAI\Skills\ folder, or explicit -Path dirs), parses each with
        ConvertFrom-GenAISkillFile, records valid ones in $script:GenAISkills, and registers a
        'Prompt'-type slash command per skill whose action returns Get-GenAISkillPrompt (so the
        dispatcher sends the composed prompt to the AI). This is the "progressive disclosure" analog:
        only the name + description live in the registry until the skill is invoked.

        The module root is passed in (not read from $PSScriptRoot) because /reload recreates functions
        via [scriptblock]::Create(), which strips a function's file origin.
    .PARAMETER Path
        Explicit directories to scan. When omitted, uses -BuiltinPath plus the per-user Skills folder.
    .PARAMETER BuiltinPath
        The module's built-in Skills folder (e.g. <ModuleBase>\Skills). Used only when -Path is omitted.
    .PARAMETER PassThru
        Emit the list of loaded skill names.
    .EXAMPLE
        Import-GenAISkill -BuiltinPath (Join-Path $PSScriptRoot 'Skills')
    .NOTES
        Windows PowerShell 5.1. Private (not exported). A skill whose name collides with an existing
        command is skipped (built-ins are never clobbered).
    #>
    [CmdletBinding()]
    param(
        [string[]]$Path,
        [string]$BuiltinPath,
        [switch]$PassThru
    )

    if ($null -eq $script:GenAISkills) { $script:GenAISkills = @{} }

    if (-not $Path -or $Path.Count -eq 0) {
        $Path = @()
        if (-not [string]::IsNullOrWhiteSpace($BuiltinPath)) { $Path += $BuiltinPath }
        $base = $env:APPDATA
        if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
        if (-not [string]::IsNullOrWhiteSpace($base)) { $Path += (Join-Path $base 'PowerGenAI\Skills') }
    }

    $loaded = @()
    foreach ($dir in $Path) {
        if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir)) { continue }
        $files = @(Get-ChildItem -Path $dir -Recurse -Filter 'SKILL.md' -File -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            try { $content = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 } catch { continue }
            $skill = ConvertFrom-GenAISkillFile -Content $content
            if (-not $skill.IsValid) {
                Write-Verbose ("Skipping skill '" + $f.FullName + "': " + $skill.Error)
                continue
            }
            $name = (($skill.Name) -replace '\s+', '-').ToLower()
            if ($script:GenAISlashCommands.ContainsKey($name)) {
                Write-Verbose ("Skill name '/" + $name + "' conflicts with an existing command; skipping.")
                continue
            }
            $skill.Name = $name
            $skill.Source = $f.FullName
            $script:GenAISkills[$name] = $skill

            $thisSkill = $skill
            $action = {
                param($CommandInput)
                Get-GenAISkillPrompt -Skill $thisSkill -UserInput $CommandInput
            }.GetNewClosure()

            $desc = $skill.Description
            if ([string]::IsNullOrWhiteSpace($desc)) { $desc = 'AI skill' }
            Register-GenAISlashCommand -Name $name -Description ("[skill] " + $desc) -Type 'Prompt' -Action $action
            $loaded += $name
        }
    }

    if ($PassThru) { return $loaded }
}

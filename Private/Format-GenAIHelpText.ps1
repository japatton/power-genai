function Format-GenAIHelpText {
    <#
    .SYNOPSIS
        Renders the command registry grouped by the /help taxonomy into role-tagged rows (pure).
    .DESCRIPTION
        For each category in order, emits a 'header-title' heading then a 'text' line per command present
        in the registry (skipping Deprecated), tagged [AI] for Type 'Prompt' else [cmd]. Registry commands
        not in any category (built-in/user skills, new commands) go under a trailing 'OTHER' heading. Pure.
    .PARAMETER Categories
        The taxonomy from Get-GenAIHelpCategories.
    .PARAMETER Registry
        The live command registry ($script:GenAISlashCommands): name -> @{ Description; Type; Deprecated }.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure. Returns @([{ Text; Color }]).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Categories, [Parameter(Mandatory = $true)]$Registry)

    $rows = [System.Collections.Generic.List[hashtable]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $lineFor = {
        param([string]$name)
        $info = $Registry[$name]
        $tag = if ([string]$info.Type -eq 'Prompt') { '[AI]' } else { '[cmd]' }
        @{ Text = ('  /' + $name.PadRight(16) + ' ' + [string]$info.Description + ' ' + $tag); Color = 'text' }
    }
    foreach ($cat in @($Categories)) {
        $present = @(@($cat.Commands) | Where-Object { $Registry.ContainsKey($_) -and -not [bool]$Registry[$_].Deprecated })
        if ($present.Count -eq 0) { continue }
        $rows.Add(@{ Text = (' ' + [string]$cat.Title); Color = 'header-title' })
        foreach ($n in $present) { $rows.Add((& $lineFor $n)); [void]$seen.Add([string]$n) }
    }
    $other = @($Registry.Keys | Where-Object { -not $seen.Contains([string]$_) -and -not [bool]$Registry[$_].Deprecated } | Sort-Object)
    if ($other.Count -gt 0) {
        $rows.Add(@{ Text = ' OTHER'; Color = 'header-title' })
        foreach ($n in $other) { $rows.Add((& $lineFor $n)) }
    }
    return $rows.ToArray()
}

# Private/Resolve-GenAITheme.ps1
function Resolve-GenAITheme {
    <#
    .SYNOPSIS
        Returns a theme by name with every missing role inherited from the default theme.
    .DESCRIPTION
        Pure-ish. Looks the name up in $script:GenAIThemes (built-ins + user themes, if loaded) or the
        built-in registry, then fills any role the theme omits from 'default'. Unknown name -> default.
    .PARAMETER Name
        Theme name.
    .EXAMPLE
        Resolve-GenAITheme -Name 'nord'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Name = 'default')
    $reg = if ($script:GenAIThemes) { $script:GenAIThemes } else { Get-GenAIThemeRegistry }
    $default = $reg['default']; if (-not $default) { $default = (Get-GenAIThemeRegistry)['default'] }
    $theme = $reg[$Name]; if (-not $theme) { $theme = $default }
    $roles = @{}
    foreach ($k in $default.Roles.Keys) { $roles[$k] = $default.Roles[$k] }
    foreach ($k in $theme.Roles.Keys) { $roles[$k] = $theme.Roles[$k] }
    @{ Name = [string]$theme.Name; Description = [string]$theme.Description; Roles = $roles }
}

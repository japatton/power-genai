function Get-GenAIThemeConsoleColor {
    <#
    .SYNOPSIS
        Resolves a role to a ConsoleColor name for Write-Host paths (nearest-16 of the theme's RGB).
    .DESCRIPTION
        Pure. Looks up the role's RGB in the resolved theme and quantizes to the nearest of the 16
        ConsoleColors. A token that is not a theme role but IS a literal ConsoleColor name (one of
        the 16) passes through unchanged, so mixed role/literal colorizers resolve correctly on the
        Write-Host path. Anything else -> 'Gray'.
    .PARAMETER Theme
        A resolved theme from Resolve-GenAITheme.
    .PARAMETER Role
        A role token.
    .EXAMPLE
        Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'nord') -Role 'heading'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Theme, [string]$Role = 'text')
    if ($Theme.Roles.ContainsKey($Role)) {
        return (ConvertTo-GenAINearest16 -Rgb @($Theme.Roles[$Role])).Name
    }
    if ((Get-GenAIConsoleColorTable).Name -contains $Role) { return $Role }
    return 'Gray'
}

function Get-GenAIThemeConsoleColor {
    <#
    .SYNOPSIS
        Resolves a role to a ConsoleColor name for Write-Host paths (nearest-16 of the theme's RGB).
    .DESCRIPTION
        Pure. Looks up the role's RGB in the resolved theme and quantizes to the nearest of the 16
        ConsoleColors. Unknown role -> 'Gray'.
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
    if (-not $Theme.Roles.ContainsKey($Role)) { return 'Gray' }
    (ConvertTo-GenAINearest16 -Rgb @($Theme.Roles[$Role])).Name
}

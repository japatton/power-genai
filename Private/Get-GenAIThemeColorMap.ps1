# Private/Get-GenAIThemeColorMap.ps1
function Get-GenAIThemeColorMap {
    <#
    .SYNOPSIS
        Builds the token->SGR-string map for a resolved theme (roles + the 16 literal color names).
    .DESCRIPTION
        Pure. For each role: if its RGB exactly equals a canonical ConsoleColor RGB, use that color's
        4-bit code (even with -TrueColor); else "38;2;r;g;b" when -TrueColor, otherwise the nearest-16
        code (ConvertTo-GenAINearest16). The 16 literal ConsoleColor names always map to their 4-bit
        code (back-compat for any literal-color call site). Values are the SGR substring between ESC[ and m.
    .PARAMETER Theme
        A resolved theme (@{ Roles = @{ role = @(r,g,b) } }) from Resolve-GenAITheme.
    .PARAMETER TrueColor
        Emit 24-bit sequences for non-canonical role colors.
    .EXAMPLE
        Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'nord') -TrueColor
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Theme, [switch]$TrueColor)

    $table = Get-GenAIConsoleColorTable
    $canon = @{}   # "r,g,b" -> sgr code, for exact-match detection
    $map = @{}
    foreach ($c in $table) {
        $key = ($c.Rgb -join ','); $canon[$key] = [int]$c.Sgr
        $map[[string]$c.Name] = [string]([int]$c.Sgr)   # 16 literal names
    }
    foreach ($role in $Theme.Roles.Keys) {
        $rgb = @($Theme.Roles[$role]); $key = ($rgb -join ',')
        $isBg = ([string]$role).EndsWith('-bg')   # *-bg roles emit a BACKGROUND SGR (fg + 10 / 48;2)
        if ($canon.ContainsKey($key)) {
            $code = [int]$canon[$key]
            $map[[string]$role] = if ($isBg) { [string]($code + 10) } else { [string]$code }
        } elseif ($TrueColor) {
            $lead = if ($isBg) { '48;2;' } else { '38;2;' }
            $map[[string]$role] = $lead + [int]$rgb[0] + ';' + [int]$rgb[1] + ';' + [int]$rgb[2]
        } else {
            $n16 = [int](ConvertTo-GenAINearest16 -Rgb $rgb).Sgr
            $map[[string]$role] = if ($isBg) { [string]($n16 + 10) } else { [string]$n16 }
        }
    }
    $map
}

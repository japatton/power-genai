function ConvertFrom-GenAIThemeFile {
    <#
    .SYNOPSIS
        Parses and validates one JSON theme file into a theme object.
    .DESCRIPTION
        Reads { name?, description?, roles: { role: "#RRGGBB" | [r,g,b] } }. Name defaults to the file
        base name. Only legal role tokens are kept (unknown dropped); colors parse to @(r,g,b) clamped
        0-255; malformed entries are skipped with a warning. Returns the theme object, or $null if the
        file can't be read or parsed (never throws).
    .PARAMETER Path
        Path to the .json theme file.
    .EXAMPLE
        ConvertFrom-GenAIThemeFile -Path ~/AppData/Roaming/PowerGenAI/Themes/ocean.json
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    $legal = @('text','heading','code','fence','bold','glyph-ok','glyph-warn','glyph-err',
        'table-border','table-header','header-title','header-meta','separator','status','input',
        'user-echo','notice-info','notice-warn','notice-error','notice-dim')
    try { $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop } catch { return $null }
    try { $obj = $raw | ConvertFrom-Json -ErrorAction Stop } catch { Write-Warning "Theme '$Path': invalid JSON"; return $null }

    $clamp = { param($v) [Math]::Max(0, [Math]::Min(255, [int]$v)) }
    $parseColor = {
        param($val)
        if ($val -is [string] -and $val -match '^#?([0-9a-fA-F]{6})$') {
            $h = $Matches[1]
            return @([Convert]::ToInt32($h.Substring(0,2),16), [Convert]::ToInt32($h.Substring(2,2),16), [Convert]::ToInt32($h.Substring(4,2),16))
        }
        $arr = @($val)
        if ($arr.Count -eq 3) {
            foreach ($el in $arr) {
                if ($el -isnot [int] -and $el -isnot [double] -and -not ([int]::TryParse([string]$el, [ref]([int]0)))) { return $null }
            }
            return @((& $clamp $arr[0]), (& $clamp $arr[1]), (& $clamp $arr[2]))
        }
        return $null
    }

    $roles = @{}
    if ($obj.roles) {
        foreach ($prop in $obj.roles.PSObject.Properties) {
            if ($legal -notcontains $prop.Name) { continue }
            $rgb = & $parseColor $prop.Value
            if ($null -eq $rgb) { Write-Warning "Theme '$Path': bad color for '$($prop.Name)'"; continue }
            $roles[$prop.Name] = $rgb
        }
    }
    $name = if ($obj.name) { [string]$obj.name } else { [IO.Path]::GetFileNameWithoutExtension($Path) }
    @{ Name = $name; Description = [string]$obj.description; Roles = $roles }
}

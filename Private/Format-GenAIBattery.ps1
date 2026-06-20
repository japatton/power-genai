# Private/Format-GenAIBattery.ps1
function Format-GenAIBattery {
    <#
    .SYNOPSIS
        Formats a battery reading into header display text + a level color role.
    .DESCRIPTION
        Pure. Returns @{ Text; Role }. When -Present is $false, both are empty (nothing renders).
        Otherwise Text is the percentage (clamped 0..100) prefixed with a lightning bolt when
        -Charging, and Role is a semantic color role by charge level: 'notice-error' (red) below 20%,
        'notice-warn' (amber) below 40%, else 'glyph-ok' (green). The level color is independent of
        charging (a charging-but-critical battery still reads red). The bolt is [char]0x26A1.
    .PARAMETER Percent
        Battery charge 0-100 (clamped).
    .PARAMETER Charging
        Whether the system is on AC / charging (adds the bolt prefix).
    .PARAMETER Present
        Whether a battery exists; $false yields empty text+role.
    .EXAMPLE
        Format-GenAIBattery -Percent 87 -Charging $true -Present $true
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [int]$Percent = 0,
        [bool]$Charging = $false,
        [bool]$Present = $false
    )

    if (-not $Present) { return @{ Text = ''; Role = '' } }
    $p = [Math]::Max(0, [Math]::Min(100, [int]$Percent))
    $role = if ($p -lt 20) { 'notice-error' } elseif ($p -lt 40) { 'notice-warn' } else { 'glyph-ok' }
    $prefix = if ($Charging) { [string][char]0x26A1 + ' ' } else { '' }
    return @{ Text = ($prefix + $p + '%'); Role = $role }
}

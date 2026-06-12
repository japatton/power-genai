function Get-GenAITerminalCapability {
    <#
    .SYNOPSIS
        Reports the terminal's visual capabilities (truecolor, sixel, animation) from environment signals.
    .DESCRIPTION
        Pure given the environment. TrueColor: Windows Terminal (WT_SESSION) or COLORTERM
        'truecolor'. Sixel: Windows Terminal minus the POWERGENAI_NOSIXEL opt-out (WT 1.22+
        renders sixel; older builds would print garbage - NOSIXEL is the escape hatch).
        Anim: neither POWERGENAI_NOANIM nor POWERGENAI_NOCOLOR set. Never probes the terminal.
    .EXAMPLE
        $caps = Get-GenAITerminalCapability
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()

    $wt = -not [string]::IsNullOrEmpty($env:WT_SESSION)
    return @{
        TrueColor = ($wt -or ($env:COLORTERM -eq 'truecolor'))
        Sixel     = ($wt -and [string]::IsNullOrEmpty($env:POWERGENAI_NOSIXEL))
        Anim      = ([string]::IsNullOrEmpty($env:POWERGENAI_NOANIM) -and [string]::IsNullOrEmpty($env:POWERGENAI_NOCOLOR))
    }
}

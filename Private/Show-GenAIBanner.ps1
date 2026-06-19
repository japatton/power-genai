function Format-GenAIBanner {
    <#
    .SYNOPSIS
        Builds the static PowerGenAI startup banner as a single string.
    .DESCRIPTION
        Pure helper (no I/O). Renders the original mascot ([~_~]) plus the session info block and a
        tagline. Colour is applied with 4-bit ANSI escape codes (the palette users can theme for
        accessibility) only when -UseAnsi is set; otherwise the string is plain text for hosts
        without VT support.

        The ESC character is produced with [char]27 (the `e shorthand also works under pwsh 7.6+
        but [char]27 was used originally for PS 5.1 compatibility).
    .PARAMETER Model
        Active model id shown in the info block (truncated if very long).
    .PARAMETER Path
        Working directory shown in the info block (head-truncated if very long).
    .PARAMETER Version
        Module version string shown next to the wordmark.
    .PARAMETER Tagline
        The tagline shown under the mascot.
    .PARAMETER UseAnsi
        When set, embed ANSI colour codes; when not, emit plain text.
    .PARAMETER AccentSgr
        SGR substring (between ESC[ and m) for the wordmark accent. Defaults to '96' (bright cyan),
        which equals the default theme's 'header-title' role, so themes drive the banner accent while
        the default stays pixel-identical to before. Only used when -UseAnsi is set.
    .EXAMPLE
        Format-GenAIBanner -Model (Get-GenAIDefaultModel) -Path 'C:\' -UseAnsi $true
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same inputs -> same string.
    #>
    [CmdletBinding()]
    param(
        [string]$Model = '',
        [string]$Path = '',
        [string]$Version = '2.0.0',
        [string]$Tagline = 'Secure DoD GenAI, right in your shell.',
        [bool]$UseAnsi = $false,
        [string]$AccentSgr = '96'
    )

    $e = [char]27
    if ($UseAnsi) {
        $accent = if ([string]::IsNullOrWhiteSpace($AccentSgr)) { '96' } else { $AccentSgr }
        $cReset = "$e[0m"; $cFig = "$e[91m"; $cWord = "$e[${accent}m"; $cDim = "$e[90m"; $cVal = "$e[97m"
    } else {
        $cReset = ''; $cFig = ''; $cWord = ''; $cDim = ''; $cVal = ''
    }

    # Keep the info block tidy: clip an over-long model, head-truncate an over-long path.
    $m = [string]$Model
    if ($m.Length -gt 48) { $m = $m.Substring(0, 45) + '...' }
    $p = [string]$Path
    if ($p.Length -gt 48) { $p = '...' + $p.Substring($p.Length - 45) }

    # Original [~_~] mascot on the left, session info welded to the right, tagline beneath.
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("  $cFig[~_~]$cReset    $cWord" + 'PowerGenAI' + "$cReset $cDim" + "v$Version$cReset")
    $lines.Add("  $cFig/| |\$cReset    $cDim" + 'Model: ' + "$cReset$cVal$m$cReset")
    $lines.Add("  $cFig/   \$cReset    $cDim" + 'Path:  ' + "$cReset$cVal$p$cReset")
    $lines.Add('')
    $lines.Add("  $cDim$Tagline$cReset")

    return ($lines -join "`n")
}

function Test-GenAIColorSupported {
    <#
    .SYNOPSIS
        Reports whether the current host can render the ANSI-coloured banner.
    .DESCRIPTION
        Returns $false when output is redirected (piped/captured), when there is no interactive
        RawUI host, or when the user opts out via the POWERGENAI_NOCOLOR environment variable.
        Any failure probing the host is treated as "not supported" so the banner degrades to plain
        text safely.
    .EXAMPLE
        if (Test-GenAIColorSupported) { '<colour>' } else { '<plain>' }
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    try {
        if ($env:POWERGENAI_NOCOLOR) { return $false }
        if ([Console]::IsOutputRedirected) { return $false }
        if (-not $Host -or -not $Host.UI -or -not $Host.UI.RawUI) { return $false }
        return $true
    } catch {
        Write-Verbose "Colour capability probe failed: $_"
        return $false
    }
}

function Show-GenAIBanner {
    <#
    .SYNOPSIS
        Clears the screen and draws the static PowerGenAI startup banner.
    .DESCRIPTION
        Renders the [~_~] mascot + session info + tagline, coloured with ANSI when the host
        supports it (see Test-GenAIColorSupported) and plain text when it does not.
    .PARAMETER Model
        Active model id to display.
    .EXAMPLE
        Show-GenAIBanner -Model (Get-GenAIDefaultModel)
    .NOTES
        PowerShell 7.6+. Private (not exported). Called by Start-GenAIChat.
    #>
    [CmdletBinding()]
    param(
        [string]$Model = ''
    )

    Clear-Host
    $useAnsi = Test-GenAIColorSupported
    $ver = '2.0.0'
    $moduleInfo = Get-Module PowerGenAI
    if ($moduleInfo -and $moduleInfo.Version) { $ver = $moduleInfo.Version.ToString() }

    # Wordmark accent follows the active theme's 'header-title' role (default = bright cyan, SGR 96,
    # so the default theme is byte-identical to the original banner). Best-effort: any failure here
    # falls back to the default accent rather than blocking startup.
    $accent = '96'
    if ($useAnsi) {
        try {
            $theme = if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }
            $trueColor = [bool](Get-GenAITerminalCapability).TrueColor
            $map = Get-GenAIThemeColorMap -Theme $theme -TrueColor:$trueColor
            if ($map.ContainsKey('header-title')) { $accent = [string]$map['header-title'] }
        } catch {
            Write-Verbose "Banner accent theme resolve failed: $_"
        }
    }

    Write-Host ''
    Write-Host (Format-GenAIBanner -Model $Model -Path (Get-Location).Path -Version $ver -UseAnsi $useAnsi -AccentSgr $accent)
    Write-Host ''
}

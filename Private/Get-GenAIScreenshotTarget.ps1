function Get-GenAIScreenshotTarget {
    <#
    .SYNOPSIS
        Resolves where a /screenshot goes from the raw argument (pure; no capture, no IO writes).
    .DESCRIPTION
        Mirrors the path logic of Export-GenAIConversation. Returns a hashtable describing the
        destination: Mode 'Clip' (copy image to clipboard) or 'File' with a resolved Path.
        'clip' (case-insensitive) -> Clip. Empty arg -> shot-<Timestamp>.png under the session dir
        (or %APPDATA%\PowerGenAI\screenshots when no session). A relative path joins under the
        session dir when one is set; a rooted path (or relative with no session) is used as-is.
    .PARAMETER Arg
        The trimmed, de-quoted command argument ('', a path, or 'clip').
    .PARAMETER SessionDir
        The active session working directory, or '' / $null when none.
    .PARAMETER Timestamp
        Timestamp string for the default filename (e.g. 'yyyyMMdd-HHmmss').
    .NOTES
        PowerShell 7.6+. Private helper for /screenshot.
    #>
    [CmdletBinding()]
    param(
        [string]$Arg,
        [string]$SessionDir,
        [Parameter(Mandatory)][string]$Timestamp
    )

    if ($Arg -and $Arg.Trim() -eq 'clip') {
        return @{ Mode = 'Clip'; Path = $null }
    }

    if ([string]::IsNullOrWhiteSpace($Arg)) {
        $baseDir = if (-not [string]::IsNullOrWhiteSpace($SessionDir)) {
            $SessionDir
        } else {
            Join-Path $env:APPDATA 'PowerGenAI\screenshots'
        }
        return @{ Mode = 'File'; Path = (Join-Path $baseDir "shot-$Timestamp.png") }
    }

    if (-not [System.IO.Path]::IsPathRooted($Arg) -and -not [string]::IsNullOrWhiteSpace($SessionDir)) {
        return @{ Mode = 'File'; Path = (Join-Path $SessionDir $Arg) }
    }

    return @{ Mode = 'File'; Path = $Arg }
}

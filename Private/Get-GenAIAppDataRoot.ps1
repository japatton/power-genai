# Private/Get-GenAIAppDataRoot.ps1
function Get-GenAIAppDataRoot {
    <#
    .SYNOPSIS
        Resolves the per-user PowerGenAI data root directory, cross-platform.
    .DESCRIPTION
        Returns %APPDATA%\PowerGenAI on Windows (falling back to %USERPROFILE%), $HOME/.config/PowerGenAI
        on macOS/Linux where neither Windows variable exists, and the system temp dir as a last resort.
        The single source for the app-data base — every persistence path (Sessions, Tasks, Themes,
        Skills, Roles, history, exports, screenshots, POWERGENAI.md) resolves under this root.
    .EXAMPLE
        Join-Path (Get-GenAIAppDataRoot) 'Sessions'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure resolution — creates nothing on disk.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($base) -and -not [string]::IsNullOrWhiteSpace($env:HOME)) {
        $base = Join-Path $env:HOME '.config'
    }
    if ([string]::IsNullOrWhiteSpace($base)) { $base = [IO.Path]::GetTempPath() }
    return (Join-Path $base 'PowerGenAI')
}

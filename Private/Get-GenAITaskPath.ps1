function Get-GenAITaskPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where task records live (%APPDATA%\PowerGenAI\Tasks).
    .DESCRIPTION
        Falls back to %USERPROFILE% then %TEMP% if APPDATA is unset. Runtime user data; not shipped state.
    .EXAMPLE
        $dir = Get-GenAITaskPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    $base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
    return (Join-Path $base 'PowerGenAI\Tasks')
}

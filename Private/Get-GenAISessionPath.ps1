function Get-GenAISessionPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where session records live.
    .DESCRIPTION
        Resolves to %APPDATA%\PowerGenAI\Sessions (falling back to %USERPROFILE% then %TEMP% if
        APPDATA is unset). Runtime user data, like the conversations dir - not shipped state.
    .EXAMPLE
        $dir = Get-GenAISessionPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    $base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
    return (Join-Path $base 'PowerGenAI\Sessions')
}

function Get-GenAIHistoryPath {
    <#
    .SYNOPSIS
        Returns the per-user file path for the persisted REPL input history.
    .DESCRIPTION
        Resolves to %APPDATA%\PowerGenAI\history.txt (falling back to %USERPROFILE% then %TEMP% if
        APPDATA is unset). This is runtime user data, like Logs\ - not part of the shipped module.
    .EXAMPLE
        $p = Get-GenAIHistoryPath
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    $base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
    return (Join-Path $base 'PowerGenAI\history.txt')
}

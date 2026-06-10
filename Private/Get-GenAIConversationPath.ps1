function Get-GenAIConversationPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where saved conversations live.
    .DESCRIPTION
        Resolves to %APPDATA%\PowerGenAI\conversations (falling back to %USERPROFILE% then %TEMP% if
        APPDATA is unset). Runtime user data, like the input history - not part of the shipped module.
    .EXAMPLE
        $dir = Get-GenAIConversationPath
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    $base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
    return (Join-Path $base 'PowerGenAI\conversations')
}

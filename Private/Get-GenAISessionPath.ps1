function Get-GenAISessionPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where session records live.
    .DESCRIPTION
        Resolves to Sessions under the app-data root (Get-GenAIAppDataRoot: %APPDATA%\PowerGenAI on
        Windows, ~/.config/PowerGenAI elsewhere). Runtime user data, like the conversations dir - not shipped state.
    .EXAMPLE
        $dir = Get-GenAISessionPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    return (Join-Path (Get-GenAIAppDataRoot) 'Sessions')
}

function Get-GenAIHistoryPath {
    <#
    .SYNOPSIS
        Returns the per-user file path for the persisted REPL input history.
    .DESCRIPTION
        Resolves to history.txt under the app-data root (Get-GenAIAppDataRoot: %APPDATA%\PowerGenAI on
        Windows, ~/.config/PowerGenAI elsewhere). Runtime user data, like Logs\ - not part of the shipped module.
    .EXAMPLE
        $p = Get-GenAIHistoryPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    return (Join-Path (Get-GenAIAppDataRoot) 'history.txt')
}

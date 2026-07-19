function Get-GenAITaskPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where task records live (%APPDATA%\PowerGenAI\Tasks).
    .DESCRIPTION
        Resolves to Tasks under the app-data root (Get-GenAIAppDataRoot). Runtime user data; not shipped state.
    .EXAMPLE
        $dir = Get-GenAITaskPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    return (Join-Path (Get-GenAIAppDataRoot) 'Tasks')
}

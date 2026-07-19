function Get-GenAIConversationPath {
    <#
    .SYNOPSIS
        Returns the per-user directory where saved conversations live.
    .DESCRIPTION
        Resolves to conversations under the app-data root (Get-GenAIAppDataRoot: %APPDATA%\PowerGenAI on
        Windows, ~/.config/PowerGenAI elsewhere). Runtime user data, like the input history - not part of the shipped module.
    .EXAMPLE
        $dir = Get-GenAIConversationPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    return (Join-Path (Get-GenAIAppDataRoot) 'conversations')
}

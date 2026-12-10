function Get-GenAIInteractiveCommandName {
    <#
    .SYNOPSIS
        Names of the slash commands that render themselves live and prompt inline.
    .DESCRIPTION
        One list with two readers, so they cannot drift: the TUI runs these UNCAPTURED (their
        progressive output streams via Write-GenAIOutput and their Read-GenAIPrompt prompts render in
        place), and the headless path REFUSES them, because a command that stops to ask a question
        would hang a script.
    .EXAMPLE
        $script:genAIInteractiveCommands = @(Get-GenAIInteractiveCommandName)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    return @('buildfeature', 'task')
}

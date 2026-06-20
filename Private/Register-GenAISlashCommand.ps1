function Register-GenAISlashCommand {
    <#
    .SYNOPSIS
        Registers a slash command in the in-memory command registry.
    .DESCRIPTION
        Stores an entry in $script:GenAISlashCommands keyed by Name; the chat dispatcher looks
        commands up there. 'Action' commands run for display/side effects; 'Prompt' commands
        return a string that is sent to the AI as the next user turn.
    .PARAMETER Name
        The command keyword without the leading slash, e.g. 'models'.
    .PARAMETER Action
        The scriptblock to run; it receives the argument string as its first positional parameter.
    .PARAMETER Description
        One-line description shown by /help.
    .PARAMETER Type
        'Action' (default, runs locally) or 'Prompt' (feeds a generated prompt to the AI).
    .EXAMPLE
        Register-GenAISlashCommand -Name 'ping' -Description 'Ping a host' -Type 'Action' -Action { param($CommandInput) ... }
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    param (
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][scriptblock]$Action,
        [Parameter(Mandatory=$true)][string]$Description,
        [ValidateSet("Action","Prompt")][string]$Type = "Action",
        [switch]$Deprecated
    )
    # Type 'Action' executes quietly (like /clear or /models).
    # Type 'Prompt' generates a string that is injected into the AI chat stream (like /review).

    $script:GenAISlashCommands[$Name] = @{
        Action = $Action
        Description = $Description
        Type = $Type
        Deprecated = [bool]$Deprecated
    }
}

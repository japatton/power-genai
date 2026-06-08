function Show-GenAICommandHelp {
    <#
    .SYNOPSIS
        Shows the full comment-based help for a registered slash command (the /man command).
    .DESCRIPTION
        Looks the command up in the slash-command registry, resolves its backing function via
        Get-GenAIActionFunction (AST), and prints Get-Help -Full for it. Falls back to the one-line
        description for commands that have no backing function (e.g. /clear). Works for both the
        module's own commands and /buildfeature-generated ones (whose template bakes in CBH).
    .PARAMETER CommandInput
        The command name to look up (with or without a leading slash), e.g. 'models' or '/triage-processes'.
    .EXAMPLE
        /man triage-processes
    .NOTES
        Windows PowerShell 5.1. Registered as /man (Type 'Action'). Local only - no gateway call.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $name = ($CommandInput -replace '^/', '').Trim().ToLower()
    if ([string]::IsNullOrWhiteSpace($name)) {
        Write-Host "Usage: /man <command>   (e.g. /man models)" -ForegroundColor Yellow
        return
    }
    if (-not $script:GenAISlashCommands.ContainsKey($name)) {
        Write-Host "Unknown command: /$name. Type /help to list commands." -ForegroundColor Red
        return
    }

    $info = $script:GenAISlashCommands[$name]
    $fn = Get-GenAIActionFunction -Action $info.Action
    if ($fn) {
        Get-Help -Name $fn -Full | Out-String | Write-Host
    } else {
        Write-Host ("/$name : " + $info.Description) -ForegroundColor Gray
        Write-Host "(no detailed help available for this command)" -ForegroundColor DarkGray
    }
}

Register-GenAISlashCommand -Name 'man' -Description 'Show full help for a command (e.g. /man triage-processes)' -Type 'Action' -Action {
    param($CommandInput)
    Show-GenAICommandHelp -CommandInput $CommandInput
}

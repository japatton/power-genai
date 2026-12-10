function Get-GenAIDispatchRoute {
    <#
    .SYNOPSIS
        Classifies one submitted input line into the route the dispatcher should take.
    .DESCRIPTION
        Pure - no IO, no state, runs nothing. The single place where "what does this line mean" is
        decided, shared by the TUI loop and the headless path so the two cannot drift, and - unlike
        the loop body, which needs a real console - fully unit-testable.

        Returns @{ Kind; Name; Args }. Kind is one of:
          Empty        blank input
          Note         '#...'  - remember the rest as standing context (Args = the note, trimmed)
          Native       '!...'  - human-typed PowerShell (Args = the command line)
          Exit         /exit or /quit
          Help         /help or ?
          Interactive  a registered command that renders itself live (uncaptured)
          Modal        a registered command run through the shell-out modal
          Prompt       a registered Prompt-type command (its action BUILDS a prompt for the model)
          Action       any other registered command (its output is captured and displayed)
          Unknown      a '/name' that is not registered
          Chat         everything else - a message for the model (Args = the whole line)

        Name is the lower-cased command name for the slash kinds; Args is the remainder of the line.
        The precedence (interactive before modal before type) mirrors the order the loop has always
        used, so a command listed as interactive is never captured even if its Type is 'Prompt'.
    .PARAMETER UserInput
        The submitted line, as typed.
    .PARAMETER Registry
        The slash-command registry (name -> @{ Type; Action; ... }).
    .PARAMETER InteractiveCommands
        Names of commands that must run uncaptured.
    .PARAMETER ModalCommands
        Names of commands that run through the shell-out modal.
    .EXAMPLE
        Get-GenAIDispatchRoute -UserInput '/code-review focus on error handling' -Registry $script:GenAISlashCommands
        # -> @{ Kind = 'Prompt'; Name = 'code-review'; Args = 'focus on error handling' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][AllowNull()][string]$UserInput,
        [hashtable]$Registry = @{},
        [string[]]$InteractiveCommands = @(),
        [string[]]$ModalCommands = @()
    )
    $line = [string]$UserInput
    if ([string]::IsNullOrWhiteSpace($line)) { return @{ Kind = 'Empty'; Name = ''; Args = '' } }
    if ($line.StartsWith('#')) { return @{ Kind = 'Note'; Name = ''; Args = $line.Substring(1).Trim() } }
    if ($line.StartsWith('!')) { return @{ Kind = 'Native'; Name = ''; Args = $line.Substring(1) } }
    if (-not ($line.StartsWith('/') -or $line -eq '?')) { return @{ Kind = 'Chat'; Name = ''; Args = $line } }

    $parts = $line -split ' ', 2
    $name = $parts[0].Replace('/', '').Replace('?', 'help').ToLower()
    $cmdArgs = if ($parts.Length -gt 1) { $parts[1] } else { '' }

    $kind = 'Unknown'
    if ($name -match '^(exit|quit)$') { $kind = 'Exit' }
    elseif ($name -eq 'help') { $kind = 'Help' }
    elseif ($Registry -and $Registry.ContainsKey($name)) {
        if (@($InteractiveCommands) -contains $name) { $kind = 'Interactive' }
        elseif (@($ModalCommands) -contains $name) { $kind = 'Modal' }
        elseif ([string]$Registry[$name].Type -eq 'Prompt') { $kind = 'Prompt' }
        else { $kind = 'Action' }
    }
    return @{ Kind = $kind; Name = $name; Args = $cmdArgs }
}

function Get-GenAITuiAutocomplete {
    <#
    .SYNOPSIS
        Pure: computes the live slash-command autocomplete popup state from the input buffer.
    .DESCRIPTION
        The single source of the dropdown's match/visibility rule, shared by the TUI reducer
        (Update-GenAITuiState) and rendered by Get-GenAITuiFrame. Given the current input buffer and
        the registered command metadata, it returns the popup descriptor:

            @{ Visible = [bool]; Candidates = @( @{ Name; Description; Type } ... ); Selected = 0 }

        The popup is Visible only while a slash command is being typed - the buffer matches
        '^/(\S*)$' (a leading '/', no space yet) AND at least one command name starts with the typed
        partial (case-insensitive). The candidate set is the registered commands plus the built-in
        help/exit/quit pseudo-commands - the SAME set Step-GenAILineEditor's Tab completion uses - so
        the dropdown and Tab agree. Candidates are sorted by name and Selected resets to 0 (the TUI
        reducer owns subsequent Up/Down movement via CompletionMove).
    .PARAMETER Buffer
        The current input line buffer.
    .PARAMETER CommandMeta
        Hashtable keyed by command name (without leading '/') -> @{ Description = string; Type = string;
        Deprecated = bool (optional) }. Commands whose Deprecated flag is set are filtered out of the
        candidate list (they still run when typed in full). Typically built from $script:GenAISlashCommands
        by the TUI loop.
    .EXAMPLE
        Get-GenAITuiAutocomplete -Buffer '/mod' -CommandMeta @{ model = @{ Description = 'Switch model'; Type = 'Action' } }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: no I/O, no state mutation.
    #>
    [CmdletBinding()]
    param(
        [string]$Buffer = '',
        [hashtable]$CommandMeta = @{}
    )

    $hidden = @{ Visible = $false; Candidates = @(); Selected = 0; Kind = 'command' }

    $m = [regex]::Match([string]$Buffer, '^/(\S*)$')
    if (-not $m.Success) { return $hidden }
    $partial = $m.Groups[1].Value.ToLower()

    # Built-in pseudo-commands mirror Step-GenAILineEditor's Tab candidate set; real registry
    # metadata (if a command of the same name exists) takes precedence over these defaults.
    $meta = @{
        help = @{ Description = 'List all commands'; Type = 'Action' }
        exit = @{ Description = 'End the session';   Type = 'Action' }
        quit = @{ Description = 'End the session';   Type = 'Action' }
    }
    foreach ($k in $CommandMeta.Keys) { $meta[[string]$k] = $CommandMeta[$k] }

    $names = @($meta.Keys | Where-Object { $_.ToLower().StartsWith($partial) -and -not $meta[$_].Deprecated } | Sort-Object)
    if ($names.Count -eq 0) { return $hidden }

    $candidates = @($names | ForEach-Object {
        $entry = $meta[$_]
        $desc = if ($entry -and $entry.Description) { [string]$entry.Description } else { '' }
        $type = if ($entry -and $entry.Type) { [string]$entry.Type } else { 'Action' }
        @{ Name = [string]$_; Description = $desc; Type = $type }
    })

    return @{ Visible = $true; Candidates = $candidates; Selected = 0; Kind = 'command' }
}

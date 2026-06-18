function Get-GenAITuiCompletionState {
    <#
    .SYNOPSIS
        Resolves the active editor autocomplete popup: slash-command first, then @-file path.
    .DESCRIPTION
        The single entry point the TUI reducer uses to (re)compute $State.Autocomplete after an edit or
        an accept. It tries the pure slash-command matcher (Get-GenAITuiAutocomplete) first; if that is
        not visible and a working directory is supplied, it falls back to the filesystem-backed @-path
        matcher (Get-GenAITuiPathComplete). Both return the same popup shape (Visible/Candidates/
        Selected) plus a Kind tag ('command' or 'path') the accept logic uses to apply the choice.
    .PARAMETER Buffer
        The current input line buffer.
    .PARAMETER Cursor
        The 0-based cursor position (used by the @-path matcher).
    .PARAMETER CommandMeta
        Name -> @{ Description; Type } map for the slash-command matcher.
    .PARAMETER Cwd
        Working directory for @-path resolution; empty disables @-path completion (keeps it pure).
    .EXAMPLE
        Get-GenAITuiCompletionState -Buffer '/mo' -Cursor 3 -CommandMeta $meta -Cwd $pwd
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$Buffer = '',
        [int]$Cursor = 0,
        [hashtable]$CommandMeta = @{},
        [string]$Cwd = ''
    )

    $ac = Get-GenAITuiAutocomplete -Buffer $Buffer -CommandMeta $CommandMeta
    if (-not $ac.Visible -and -not [string]::IsNullOrEmpty($Cwd)) {
        $ac = Get-GenAITuiPathComplete -Buffer $Buffer -Cursor $Cursor -BaseDir $Cwd
    }
    return $ac
}

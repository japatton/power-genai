function Get-GenAIEditorState {
    <#
    .SYNOPSIS
        Returns a fresh line-editor state hashtable (pure factory).
    .DESCRIPTION
        Seeds every field the editor and the vim reducer use, with VimMode 'Insert' (a fresh line
        always starts in Insert). Used at every init/reset site so vim fields exist consistently.
    .PARAMETER HistoryIndex
        Initial input-history index (usually the history count = "the new line").
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([int]$HistoryIndex = 0)
    return @{
        Buffer = ''; Cursor = 0; HistoryIndex = $HistoryIndex; Tabbed = $false
        VimMode = 'Insert'; PendingOp = ''; Pending = ''; Count = 0
        VisualAnchor = -1; Register = ''; UndoBuffer = $null; UndoCursor = 0
    }
}

function Get-GenAIEditorNext {
    <#
    .SYNOPSIS
        Copies the editor state fields out of a reducer return, dropping the transient Action/Matches.
    .DESCRIPTION
        Pure. Used by the TUI to carry the full editor state (incl. vim fields) across keystrokes
        without storing the control-signal keys.
    .PARAMETER From
        A Step-GenAILineEditor / Step-GenAIVimNormal return hashtable.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$From)
    return @{
        Buffer = [string]$From.Buffer; Cursor = [int]$From.Cursor
        HistoryIndex = [int]$From.HistoryIndex; Tabbed = [bool]$From.Tabbed
        VimMode = [string]$From.VimMode; PendingOp = [string]$From.PendingOp
        Pending = [string]$From.Pending; Count = [int]$From.Count
        VisualAnchor = [int]$From.VisualAnchor; Register = [string]$From.Register
        UndoBuffer = $From.UndoBuffer; UndoCursor = [int]$From.UndoCursor
    }
}

function Test-GenAITruthy {
    <#
    .SYNOPSIS
        Returns $true for common truthy strings (1/true/yes/on), else $false (pure).
    .PARAMETER Value
        The string to test (e.g. an env var).
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Value = '')
    return (@('1', 'true', 'yes', 'on') -contains ([string]$Value).Trim().ToLowerInvariant())
}

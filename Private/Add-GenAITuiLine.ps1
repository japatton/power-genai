function Add-GenAITuiLine {
    <#
    .SYNOPSIS
        Appends a display line to the TUI conversation buffer (cap, scroll stability, counters).
    .DESCRIPTION
        Mutates the passed state: appends @{ Text; Color }; when the user is scrolled up
        (ScrollOffset > 0) the offset grows by the new line's wrapped visual-row count so the
        view stays put, and NewWhileScrolled increments for the status indicator. The buffer is
        capped at 5000 logical lines: trimming shifts selection line indexes down (clearing the
        selection if it falls off the start).
    .PARAMETER State
        The TUI state hashtable.
    .PARAMETER Text
        Line text (no newlines; callers split first).
    .PARAMETER Color
        ConsoleColor name for the line.
    .EXAMPLE
        Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color
    .NOTES
        PowerShell 7.6+. Private (not exported). Deterministic state transform (no I/O).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [AllowEmptyString()][string]$Text = '',
        [string]$Color = 'Gray',
        [object[]]$Segments = $null
    )

    $cap = 5000
    $line = @{ Text = $Text; Color = $Color }
    if ($Segments) { $line.Segments = @($Segments) }
    $State.Lines.Add($line)

    if ([int]$State.ScrollOffset -gt 0) {
        $w = [Math]::Max(1, [int]$State.Width)
        $visualRows = if ($Text.Length -eq 0) { 1 } else { [int][Math]::Ceiling($Text.Length / [double]$w) }
        $State.ScrollOffset = [int]$State.ScrollOffset + $visualRows
        $State.NewWhileScrolled = [int]$State.NewWhileScrolled + 1
    }

    if ($State.Lines.Count -gt $cap) {
        $trim = $State.Lines.Count - $cap
        $State.Lines.RemoveRange(0, $trim)
        if ($State.Selection.Active) {
            $State.Selection.Anchor.Line = [int]$State.Selection.Anchor.Line - $trim
            $State.Selection.Focus.Line = [int]$State.Selection.Focus.Line - $trim
            if ($State.Selection.Anchor.Line -lt 0 -or $State.Selection.Focus.Line -lt 0) {
                $State.Selection.Active = $false
                $State.Selection.Dragging = $false
            }
        }
    }

    $State.LinesVersion = [int]$State.LinesVersion + 1
}

function Get-GenAITuiSelectionText {
    <#
    .SYNOPSIS
        Extracts the selected text from the TUI conversation buffer.
    .DESCRIPTION
        Pure. Normalizes anchor/focus order (a reversed upward drag selects the same text),
        slices the logical lines, and joins multi-line selections with newlines. Returns ''
        when no selection is active.
    .PARAMETER State
        The TUI state (uses .Lines and .Selection).
    .EXAMPLE
        $text = Get-GenAITuiSelectionText -State $state
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([hashtable]$State)

    $sel = $State.Selection
    if (-not $sel -or -not $sel.Active) { return '' }
    $a = $sel.Anchor; $b = $sel.Focus
    if (($b.Line -lt $a.Line) -or ($b.Line -eq $a.Line -and $b.Char -lt $a.Char)) {
        $t = $a; $a = $b; $b = $t
    }

    if ($a.Line -eq $b.Line) {
        $text = [string]$State.Lines[$a.Line].Text
        $start = [Math]::Min([int]$a.Char, $text.Length)
        $end = [Math]::Min([int]$b.Char, $text.Length)
        return $text.Substring($start, [Math]::Max(0, $end - $start))
    }

    $parts = [System.Collections.Generic.List[string]]::new()
    $first = [string]$State.Lines[$a.Line].Text
    $parts.Add($first.Substring([Math]::Min([int]$a.Char, $first.Length)))
    for ($i = $a.Line + 1; $i -lt $b.Line; $i++) { $parts.Add([string]$State.Lines[$i].Text) }
    $last = [string]$State.Lines[$b.Line].Text
    $parts.Add($last.Substring(0, [Math]::Min([int]$b.Char, $last.Length)))
    return ($parts -join "`n")
}

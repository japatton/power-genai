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
    $newIndex = $State.Lines.Count - 1

    $contentW = Get-GenAITuiContentWidth -State $State

    if ([int]$State.ScrollOffset -gt 0) {
        # Count the REAL wrapped rows at the content width (word wrapping can exceed any
        # ceiling estimate, and the frame wraps at contentW, not the full frame width).
        $visualRows = @(Get-GenAITuiVisualRowsForLine -Line $line -LineIndex $newIndex -Width $contentW).Count
        if ($visualRows -lt 1) { $visualRows = 1 }
        $State.ScrollOffset = [int]$State.ScrollOffset + $visualRows
        $State.NewWhileScrolled = [int]$State.NewWhileScrolled + 1
    }

    # Wrap-cache maintenance. Decide extendability BEFORE bumping the version: the cache must currently
    # be in sync (Version == LinesVersion) and built at the same width. Otherwise the next read recomputes.
    $cache = $State.VisCache
    $canExtend = $cache -and [int]$cache.Width -eq $contentW -and [int]$cache.Version -eq [int]$State.LinesVersion
    $State.LinesVersion = [int]$State.LinesVersion + 1

    $trim = 0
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

    if ($canExtend) {
        $rows = $cache.Rows
        foreach ($r in (Get-GenAITuiVisualRowsForLine -Line $line -LineIndex $newIndex -Width $contentW)) { $rows.Add($r) }
        if ($trim -gt 0) {
            # Mirror RemoveRange(0,$trim): drop trimmed lines' rows and shift the rest down. Build NEW
            # row hashtables for kept rows so previously-returned snapshots are never mutated. Re-insert
            # keys in the SAME literal order Get-GenAITuiVisualRowsForLine uses so the copies enumerate
            # (and serialize) identically to a fresh wrap -- '@{} + $r' would scramble key order.
            $kept = [System.Collections.Generic.List[hashtable]]::new()
            foreach ($r in $rows) {
                if ([int]$r.LineIndex -lt $trim) { continue }
                $copy = @{ LineIndex = ([int]$r.LineIndex - $trim); CharStart = $r.CharStart; Length = $r.Length; Text = $r.Text; Color = $r.Color }
                if ($r.ContainsKey('Segments')) { $copy.Segments = $r.Segments }
                $kept.Add($copy)
            }
            $rows = $kept
        }
        $State.VisCache = @{ Version = [int]$State.LinesVersion; Width = $contentW; Rows = $rows }
    }
}

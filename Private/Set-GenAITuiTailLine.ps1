function Set-GenAITuiTailLine {
    <#
    .SYNOPSIS
        Replaces the LAST line of the TUI conversation buffer in place, or removes it (-Remove).
    .DESCRIPTION
        The counterpart to Add-GenAITuiLine for a line that is still being written. Keeps the same
        three things consistent that Add does:
          - the wrap cache: when it is in sync and at the current width, only the last line's
            rows are dropped and re-wrapped (a stale cache is left for the next read to rebuild);
          - the scroll position: while the user is scrolled up, the offset moves by the change in
            wrapped rows so the text they are reading does not shift;
          - the selection: one that reaches into a removed line is cleared.
        NewWhileScrolled is not touched - a line growing is not a new line.

        Returns the line now at the tail ($null after -Remove or on an empty buffer), so a caller
        can tell later whether that same object is still the last one.
    .PARAMETER State
        The TUI state hashtable.
    .PARAMETER Text
        The replacement text.
    .PARAMETER Color
        The replacement colour role.
    .PARAMETER Segments
        The replacement inline segments.
    .PARAMETER Remove
        Delete the last line instead of replacing it.
    .EXAMPLE
        $line = Set-GenAITuiTailLine -State $state -Text 'The answer is' -Color 'text'
    .NOTES
        PowerShell 7.6+. Private (not exported). Deterministic state transform (no I/O).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Mutates only the in-memory TUI state hashtable; no system or persistent state is changed, so ShouldProcess does not apply.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [AllowEmptyString()][string]$Text = '',
        [string]$Color = 'Gray',
        [object[]]$Segments = $null,
        [switch]$Remove
    )
    $last = $State.Lines.Count - 1
    if ($last -lt 0) { return $null }
    $contentW = Get-GenAITuiContentWidth -State $State
    $scrolled = ([int]$State.ScrollOffset -gt 0)
    $cache = $State.VisCache
    $inSync = $cache -and [int]$cache.Width -eq $contentW -and [int]$cache.Version -eq [int]$State.LinesVersion

    $oldRows = 0
    if ($scrolled) { $oldRows = [Math]::Max(1, @(Get-GenAITuiVisualRowsForLine -Line $State.Lines[$last] -LineIndex $last -Width $contentW).Count) }

    $line = $null
    $newRows = @()
    if ($Remove) {
        $State.Lines.RemoveAt($last)
        if ($State.Selection -and $State.Selection.Active -and
            ([int]$State.Selection.Anchor.Line -ge $last -or [int]$State.Selection.Focus.Line -ge $last)) {
            $State.Selection.Active = $false
            $State.Selection.Dragging = $false
        }
    } else {
        $line = @{ Text = $Text; Color = $Color }
        if ($Segments) { $line.Segments = @($Segments) }
        $State.Lines[$last] = $line
        $newRows = @(Get-GenAITuiVisualRowsForLine -Line $line -LineIndex $last -Width $contentW)
    }
    $State.LinesVersion = [int]$State.LinesVersion + 1

    if ($scrolled) {
        $delta = $(if ($Remove) { 0 } else { [Math]::Max(1, $newRows.Count) }) - $oldRows
        $State.ScrollOffset = [Math]::Max(0, [int]$State.ScrollOffset + $delta)
    }
    if ($inSync) {
        # The last line's rows are the last rows: drop them from the end, then append the re-wrap.
        $rows = $cache.Rows
        while ($rows.Count -gt 0 -and [int]$rows[$rows.Count - 1].LineIndex -ge $last) { $rows.RemoveAt($rows.Count - 1) }
        foreach ($r in $newRows) { $rows.Add($r) }
        $State.VisCache = @{ Version = [int]$State.LinesVersion; Width = $contentW; Rows = $rows }
    }
    return $line
}

function Update-GenAITuiStreamTail {
    <#
    .SYNOPSIS
        Puts one streamed line on screen: provisional while it is still being written, final once
        it is complete. Returns whether the reply bullet is still waiting to be drawn.
    .DESCRIPTION
        The whole of "show the line as it arrives", as a state transform the loop's two callbacks
        both call (so it is unit-tested, unlike the loop). State.StreamTail remembers the
        provisional line OBJECT and whether it carries the reply bullet.

          Line given, nothing provisional   -> append it (with the bullet if one is armed).
          Line given, provisional showing   -> replace the provisional line in place.
          Line $null, provisional showing   -> remove it (the text turned out to be a table row
                                               or a fence); an unspent bullet is handed back.
          -Final                            -> the line is complete: nothing provisional remains.

        "Provisional showing" is checked by identity against the buffer's last line. If anything
        else appended a line in between, the provisional one is simply left where it is and a new
        line is started - never a replace of somebody else's line.

        A -Final line with nothing provisional is exactly the old behaviour: one Add-GenAITuiLine.
    .PARAMETER State
        The TUI state hashtable.
    .PARAMETER Line
        @{ Text; Color; Segments }, or $null to take a provisional line down.
    .PARAMETER BulletArmed
        Whether the first line of this reply still needs its bullet.
    .PARAMETER Final
        The line is complete.
    .EXAMPLE
        $armed = Update-GenAITuiStreamTail -State $state -Line $partial -BulletArmed $armed
    .NOTES
        PowerShell 7.6+. Private (not exported). Deterministic state transform (no I/O).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Mutates only the in-memory TUI state hashtable; no system or persistent state is changed, so ShouldProcess does not apply.')]
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [hashtable]$Line = $null,
        [bool]$BulletArmed = $false,
        [switch]$Final
    )
    $tail = $State.StreamTail
    $open = [bool]($tail -and $null -ne $tail.Line -and $State.Lines.Count -gt 0 -and
        [object]::ReferenceEquals($State.Lines[$State.Lines.Count - 1], $tail.Line))
    $tailBullet = [bool]($open -and $tail.Bullet)

    if ($null -eq $Line) {
        if ($open) {
            [void](Set-GenAITuiTailLine -State $State -Remove)
            $BulletArmed = ($BulletArmed -or $tailBullet)
        }
        $State.StreamTail = $null
        return $BulletArmed
    }

    $useBullet = if ($open) { $tailBullet } else { $BulletArmed }
    $text = [string]$Line.Text
    $segments = $Line.Segments
    if ($useBullet) {
        $bullet = [string][char]0x25CF + ' '
        if ($segments) { $segments = @(@{ Text = $bullet; Color = 'heading' }) + @($segments) }
        $text = $bullet + $text
    }
    $color = [string]$Line.Color
    if ($open) {
        $shown = Set-GenAITuiTailLine -State $State -Text $text -Color $color -Segments $segments
    } else {
        Add-GenAITuiLine -State $State -Text $text -Color $color -Segments $segments
        $shown = $State.Lines[$State.Lines.Count - 1]
        $BulletArmed = $false
    }
    $State.StreamTail = if ($Final) { $null } else { @{ Line = $shown; Bullet = $useBullet } }
    return $BulletArmed
}

function Invoke-GenAITuiRender {
    <#
    .SYNOPSIS
        Writes a composed TUI frame to the console (diffed rows, synchronized output).
    .DESCRIPTION
        Thin writer over the pure pipeline: diffs against the previously rendered rows
        (Get-GenAITuiRowDiff), repositions and rewrites only changed rows inside an
        ESC[?2026h/l synchronized-output bracket, then parks the visible cursor at the frame's
        CursorRow/CursorCol (CursorRow falls back to the last row when absent, for back-compat).
        Returns the rows it rendered (the caller keeps them as 'previous').
    .PARAMETER PreviousRows
        The last rendered frame rows (empty array forces a full repaint).
    .PARAMETER Frame
        @{ Rows; CursorCol; CursorRow } from Get-GenAITuiFrame.
    .EXAMPLE
        $prev = Invoke-GenAITuiRender -PreviousRows $prev -Frame (Get-GenAITuiFrame -State $state)
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (real console required).
        Width-shrink: stale glyphs beyond the new width are clipped by Windows Terminal's own
        resize handling; rows are not EL-erased here (frame rows are full-width padded).
    #>
    [CmdletBinding()]
    param(
        [string[]]$PreviousRows = @(),
        [Parameter(Mandatory = $true)][hashtable]$Frame
    )
    $e = [char]27
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("$e[?2026h$e[?25l")
    foreach ($d in @(Get-GenAITuiRowDiff -Previous $PreviousRows -Current $Frame.Rows)) {
        [void]$sb.Append("$e[" + ([int]$d.Row + 1) + ";1H")
        [void]$sb.Append($d.Text)
    }
    $curRow = if ($Frame.ContainsKey('CursorRow') -and [int]$Frame.CursorRow -ge 1) { [int]$Frame.CursorRow } else { $Frame.Rows.Count }
    [void]$sb.Append("$e[" + $curRow + ";" + [int]$Frame.CursorCol + "H$e[?25h$e[?2026l")
    [Console]::Write($sb.ToString())
    return $Frame.Rows
}

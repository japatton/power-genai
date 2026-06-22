function Format-GenAIGitStatusLine {
    <# .SYNOPSIS Format a Get-GenAIGitStatus record into colored @{ Text; Color } lines. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Status)
    $lines = [System.Collections.Generic.List[object]]::new()
    $lines.Add(@{ Text = "On branch $($Status.Branch)"; Color = 'Cyan' })
    $staged = @($Status.Staged); $unstaged = @($Status.Unstaged); $untracked = @($Status.Untracked)
    if ($staged.Count -eq 0 -and $unstaged.Count -eq 0 -and $untracked.Count -eq 0) {
        $lines.Add(@{ Text = 'nothing to commit, working tree clean'; Color = 'Green' })
        return $lines.ToArray()
    }
    if ($staged.Count) {
        $lines.Add(@{ Text = 'Staged:'; Color = 'Gray' })
        foreach ($e in $staged) { $lines.Add(@{ Text = "  $($e.State.PadRight(9)) $($e.Path)"; Color = 'Green' }) }
    }
    if ($unstaged.Count) {
        $lines.Add(@{ Text = 'Changed (unstaged):'; Color = 'Gray' })
        foreach ($e in $unstaged) { $lines.Add(@{ Text = "  $($e.State.PadRight(9)) $($e.Path)"; Color = 'Red' }) }
    }
    if ($untracked.Count) {
        $lines.Add(@{ Text = 'Untracked:'; Color = 'Gray' })
        foreach ($p in $untracked) { $lines.Add(@{ Text = "  $p"; Color = 'DarkYellow' }) }
    }
    return $lines.ToArray()
}

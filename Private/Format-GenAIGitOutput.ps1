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

function Format-GenAIGitLogLine {
    <# .SYNOPSIS Format commit records into 'shortid  yyyy-MM-dd  subject' colored lines. #>
    [CmdletBinding()]
    param([object[]]$Commits = @())
    $lines = [System.Collections.Generic.List[object]]::new()
    foreach ($c in $Commits) {
        $short = $c.Id.Substring(0, 7)
        $date = $c.Date.ToString('yyyy-MM-dd')
        $subject = (($c.Message -split "`n", 2)[0]).Trim()
        $lines.Add(@{ Text = "$short  $date  $subject"; Color = 'Gray' })
    }
    if ($lines.Count -eq 0) { $lines.Add(@{ Text = 'no commits yet'; Color = 'DarkGray' }) }
    return $lines.ToArray()
}

function Format-GenAIGitDiffLine {
    <# .SYNOPSIS Colorize a unified diff string into @{ Text; Color } lines. #>
    [CmdletBinding()]
    param([AllowEmptyString()][string]$DiffText = '')
    $lines = [System.Collections.Generic.List[object]]::new()
    foreach ($ln in (($DiffText -replace "`r`n", "`n") -split "`n")) {
        $color = if ($ln.StartsWith('@@')) { 'Cyan' }
                 elseif ($ln.StartsWith('+')) { 'Green' }
                 elseif ($ln.StartsWith('-')) { 'Red' }
                 else { 'Gray' }
        $lines.Add(@{ Text = $ln; Color = $color })
    }
    return $lines.ToArray()
}

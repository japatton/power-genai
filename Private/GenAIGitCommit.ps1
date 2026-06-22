function New-GenAIGitCommit {
    <# .SYNOPSIS Build a tree from the index, write a commit object, and advance the current branch. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Message,
        [string]$Name = 'PowerGenAI',
        [string]$Email = 'powergenai@localhost',
        [System.DateTimeOffset]$Date = [System.DateTimeOffset]::Now
    )
    $entries = Read-GenAIGitIndex -RepoPath $RepoPath
    $tree = ConvertTo-GenAIGitTree -RepoPath $RepoPath -Entries $entries
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    $epoch = $Date.ToUnixTimeSeconds()
    $off = $Date.Offset
    $sign = if ($off.Ticks -lt 0) { '-' } else { '+' }
    $tz = '{0}{1:00}{2:00}' -f $sign, [Math]::Abs($off.Hours), [Math]::Abs($off.Minutes)
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("tree $tree`n")
    if ($head.Id) { [void]$sb.Append("parent $($head.Id)`n") }
    [void]$sb.Append("author $Name <$Email> $epoch $tz`n")
    [void]$sb.Append("committer $Name <$Email> $epoch $tz`n")
    [void]$sb.Append("`n")
    $msg = if ($Message.EndsWith("`n")) { $Message } else { "$Message`n" }
    [void]$sb.Append($msg)
    $content = [System.Text.Encoding]::UTF8.GetBytes($sb.ToString())
    $commitId = Write-GenAIGitObject -RepoPath $RepoPath -Type 'commit' -Content $content
    if ($head.Symbolic) {
        Set-GenAIGitRef -RepoPath $RepoPath -Name $head.Ref -Id $commitId
    } else {
        [System.IO.File]::WriteAllText((Join-Path $RepoPath '.git\HEAD'), "$commitId`n")
    }
    return $commitId
}

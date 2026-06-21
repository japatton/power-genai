function Get-GenAIGitLog {
    <# .SYNOPSIS Walk the commit DAG from a ref/HEAD; returns commit records newest-first. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [string]$Ref,
        [int]$Max = 0
    )
    $start = if ($Ref) { Get-GenAIGitRef -RepoPath $RepoPath -Name $Ref } else { (Get-GenAIGitHead -RepoPath $RepoPath).Id }
    if (-not $start) { return @() }

    $visited = [System.Collections.Generic.HashSet[string]]::new()
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($start)
    $records = [System.Collections.Generic.List[object]]::new()
    while ($stack.Count -gt 0) {
        $id = $stack.Pop()
        if (-not $visited.Add($id)) { continue }
        $obj = Get-GenAIGitObject -RepoPath $RepoPath -Id $id
        if ($obj.Type -ne 'commit') { continue }
        $c = ConvertFrom-GenAIGitCommit -Content $obj.Content
        $date = (ConvertFrom-GenAIGitIdentity -Line $c.Committer).Date
        $records.Add([pscustomobject]@{
            Id = $id; Tree = $c.Tree; Parents = $c.Parents
            Author = $c.Author; Committer = $c.Committer; Message = $c.Message; Date = $date
        })
        foreach ($p in $c.Parents) { $stack.Push($p) }
    }
    $ordered = $records | Sort-Object -Property @{ Expression = { $_.Date }; Descending = $true }
    $ordered = @($ordered)
    if ($Max -gt 0 -and $ordered.Count -gt $Max) { $ordered = $ordered[0..($Max - 1)] }
    return $ordered
}

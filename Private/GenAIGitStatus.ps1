function Get-GenAIGitWorkingFile {
    <# .SYNOPSIS List repo-relative non-ignored working files, pruning ignored directories. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $result = [System.Collections.Generic.List[string]]::new()
    # When the repo carries no .gitignore rules nothing is ignorable, so skip the matcher entirely
    # (it requires at least one rule). With rules present, defer to git's parent-exclusion semantics.
    $rules = Get-GenAIGitIgnoreRule -RepoPath $RepoPath
    $hasRules = $rules.Count -gt 0
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push('')   # relative dir, '' = root
    while ($stack.Count -gt 0) {
        $relDir = $stack.Pop()
        $absDir = if ($relDir) { Join-Path $RepoPath (ConvertTo-GenAINativePath $relDir) } else { $RepoPath }
        foreach ($item in (Get-ChildItem -LiteralPath $absDir -Force)) {
            if ($item.Name -eq '.git') { continue }
            $rel = if ($relDir) { "$relDir/$($item.Name)" } else { $item.Name }
            if ($item.PSIsContainer) {
                if (-not $hasRules -or -not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel -IsDir -Rules $rules)) { $stack.Push($rel) }
            } else {
                if (-not $hasRules -or -not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel -Rules $rules)) { $result.Add($rel) }
            }
        }
    }
    return $result.ToArray()
}

function Get-GenAIGitStatus {
    <# .SYNOPSIS Compare HEAD tree / index / working tree into staged, unstaged, untracked. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    $branch = if ($head.Symbolic) { $head.Ref -replace '^refs/heads/', '' } else { '(detached)' }
    $headMap = @{}
    if ($head.Id) {
        $commit = ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $RepoPath -Id $head.Id).Content
        foreach ($e in (Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $commit.Tree)) { $headMap[$e.Path] = $e.Id }
    }
    $idxMap = @{}
    foreach ($e in (Read-GenAIGitIndex -RepoPath $RepoPath)) { $idxMap[$e.Path] = $e.Id }

    $staged = [System.Collections.Generic.List[object]]::new()
    foreach ($p in $idxMap.Keys) {
        if (-not $headMap.ContainsKey($p)) { $staged.Add([pscustomobject]@{ Path = $p; State = 'added' }) }
        elseif ($headMap[$p] -ne $idxMap[$p]) { $staged.Add([pscustomobject]@{ Path = $p; State = 'modified' }) }
    }
    foreach ($p in $headMap.Keys) {
        if (-not $idxMap.ContainsKey($p)) { $staged.Add([pscustomobject]@{ Path = $p; State = 'deleted' }) }
    }

    $work = Get-GenAIGitWorkingFile -RepoPath $RepoPath
    $unstaged = [System.Collections.Generic.List[object]]::new()
    foreach ($p in $idxMap.Keys) {
        $abs = Join-Path $RepoPath (ConvertTo-GenAINativePath $p)
        if (-not (Test-Path -LiteralPath $abs)) { $unstaged.Add([pscustomobject]@{ Path = $p; State = 'deleted' }); continue }
        $bytes = [System.IO.File]::ReadAllBytes($abs)
        if ((Get-GenAIGitObjectId -Type 'blob' -Content $bytes) -ne $idxMap[$p]) {
            $unstaged.Add([pscustomobject]@{ Path = $p; State = 'modified' })
        }
    }
    $untracked = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $work) { if (-not $idxMap.ContainsKey($p)) { $untracked.Add($p) } }

    return [pscustomobject]@{
        Branch = $branch
        Staged = $staged.ToArray()
        Unstaged = $unstaged.ToArray()
        Untracked = $untracked.ToArray()
    }
}

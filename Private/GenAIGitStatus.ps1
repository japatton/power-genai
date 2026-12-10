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

function Test-GenAIGitIndexEntryFresh {
    <# .SYNOPSIS True when the index's recorded size and mtime prove a working file is unchanged.
       .DESCRIPTION The shortcut git itself uses, with git's own safety rule. An entry is trusted
       only when ALL of these hold; anything else returns $false and the caller compares content:
         - the entry carries stat data (an index written by this engine stores zeros);
         - the file's length equals the recorded size;
         - the file's mtime equals the recorded mtime, to the second, and to 100 ns when the
           index recorded a sub-second part (some git builds store 0 there);
         - the recorded mtime is strictly OLDER, in whole seconds, than the index file's own
           mtime. A file written in the same second the index was written could have been edited
           again inside that second without its size or timestamp moving ("racily clean"), so
           those are never trusted.
       Pure: takes the stat values, touches no file.
       .NOTES PowerShell 7.6+. Private. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][long]$EntrySize, [Parameter(Mandatory)][long]$EntryMtimeSec,
        [Parameter(Mandatory)][long]$EntryMtimeNsec, [Parameter(Mandatory)][long]$FileLength,
        [Parameter(Mandatory)][datetime]$FileMtimeUtc, [Parameter(Mandatory)][datetime]$IndexMtimeUtc
    )
    if ($EntryMtimeSec -le 0) { return $false }
    if ($FileLength -ne $EntrySize) { return $false }
    $fileTicks = $FileMtimeUtc.Ticks - [datetime]::UnixEpoch.Ticks
    $fileSec = [long][Math]::Floor($fileTicks / 10000000)
    if ($fileSec -ne $EntryMtimeSec) { return $false }
    if ($EntryMtimeNsec -ne 0) {
        $fileSub = $fileTicks - ($fileSec * 10000000)              # 100 ns units
        if ($fileSub -ne [long][Math]::Floor($EntryMtimeNsec / 100)) { return $false }
    }
    $indexSec = [long][Math]::Floor(($IndexMtimeUtc.Ticks - [datetime]::UnixEpoch.Ticks) / 10000000)
    return ($EntryMtimeSec -lt $indexSec)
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
    $idxEntry = @{}
    foreach ($e in (Read-GenAIGitIndex -RepoPath $RepoPath)) { $idxMap[$e.Path] = $e.Id; $idxEntry[$e.Path] = $e }
    $indexFile = [System.IO.FileInfo]::new((Join-Path $RepoPath (ConvertTo-GenAINativePath '.git/index')))
    $indexMtime = if ($indexFile.Exists) { $indexFile.LastWriteTimeUtc } else { [datetime]::MinValue }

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
        $info = [System.IO.FileInfo]::new($abs)
        if (-not $info.Exists) { $unstaged.Add([pscustomobject]@{ Path = $p; State = 'deleted' }); continue }
        # Unchanged since git last looked (same size, same mtime, not racy): skip the read and the
        # SHA-1. Hashing every tracked file was ~1 s of a status on a 691-file repo.
        $en = $idxEntry[$p]
        if (Test-GenAIGitIndexEntryFresh -EntrySize $en.Size -EntryMtimeSec $en.MtimeSec -EntryMtimeNsec $en.MtimeNsec `
                -FileLength $info.Length -FileMtimeUtc $info.LastWriteTimeUtc -IndexMtimeUtc $indexMtime) { continue }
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

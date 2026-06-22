function Convert-GenAIGitIgnoreGlob {
    <# .SYNOPSIS Translate a gitignore glob (no leading !, no trailing /) to a .NET regex body. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Glob, [switch]$Anchored)
    $sb = [System.Text.StringBuilder]::new()
    $i = 0; $n = $Glob.Length
    while ($i -lt $n) {
        $c = $Glob[$i]
        if ($c -eq '*') {
            if ($i + 1 -lt $n -and $Glob[$i + 1] -eq '*') {
                $i += 2
                if ($i -lt $n -and $Glob[$i] -eq '/') { [void]$sb.Append('(?:.*/)?'); $i++ }
                else { [void]$sb.Append('.*') }
            } else { [void]$sb.Append('[^/]*'); $i++ }
        } elseif ($c -eq '?') { [void]$sb.Append('[^/]'); $i++ }
        elseif ($c -eq '[') {
            [void]$sb.Append('['); $i++
            if ($i -lt $n -and ($Glob[$i] -eq '!' -or $Glob[$i] -eq '^')) { [void]$sb.Append('^'); $i++ }
            if ($i -lt $n -and $Glob[$i] -eq ']') { [void]$sb.Append('\]'); $i++ }
            while ($i -lt $n -and $Glob[$i] -ne ']') {
                if ($Glob[$i] -eq '\') { [void]$sb.Append('\' + $Glob[$i + 1]); $i += 2 }
                else { [void]$sb.Append($Glob[$i]); $i++ }
            }
            [void]$sb.Append(']'); $i++
        } elseif ($c -eq '\') {
            if ($i + 1 -lt $n) { [void]$sb.Append([regex]::Escape([string]$Glob[$i + 1])); $i += 2 } else { $i++ }
        } else { [void]$sb.Append([regex]::Escape([string]$c)); $i++ }
    }
    $body = $sb.ToString()
    $prefix = if ($Anchored) { '^' } else { '^(?:.*/)?' }
    return $prefix + $body + '(?:/.*)?$'
}

function Get-GenAIGitIgnoreRule {
    <# .SYNOPSIS Load all .gitignore files under RepoPath as ordered rules (shallow dirs first). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $rules = [System.Collections.Generic.List[object]]::new()
    $files = Get-ChildItem -LiteralPath $RepoPath -Recurse -File -Filter '.gitignore' -Force |
        Where-Object { $_.FullName -notmatch '\\\.git\\' } |
        Sort-Object { ($_.DirectoryName.Length) }
    foreach ($f in $files) {
        $base = $f.DirectoryName.Substring($RepoPath.Length).TrimStart('\') -replace '\\', '/'
        foreach ($raw in (Get-Content -LiteralPath $f.FullName)) {
            $line = $raw -replace '\s+$', ''
            if ($line -eq '' -or $line.StartsWith('#')) { continue }
            $neg = $false
            if ($line.StartsWith('!')) { $neg = $true; $line = $line.Substring(1) }
            elseif ($line.StartsWith('\#') -or $line.StartsWith('\!')) { $line = $line.Substring(1) }
            $dirOnly = $false
            if ($line.EndsWith('/')) { $dirOnly = $true; $line = $line.Substring(0, $line.Length - 1) }
            $anchored = $line.TrimEnd('/').Contains('/')
            if ($line.StartsWith('/')) { $line = $line.Substring(1) }
            $rules.Add([pscustomobject]@{
                Base = $base; Negation = $neg; DirOnly = $dirOnly
                Regex = (Convert-GenAIGitIgnoreGlob -Glob $line -Anchored:$anchored)
            })
        }
    }
    return $rules.ToArray()
}

function Test-GenAIGitIgnored {
    <# .SYNOPSIS Decide whether RelPath is ignored, matching git's ignore precedence/semantics. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$RelPath, [switch]$IsDir)
    $rel = $RelPath -replace '\\', '/'
    $rules = Get-GenAIGitIgnoreRule -RepoPath $RepoPath
    $ignored = $false
    foreach ($r in $rules) {
        # rule applies only to paths under its base directory
        if ($r.Base -ne '' -and -not ($rel -eq $r.Base -or $rel.StartsWith($r.Base + '/'))) { continue }
        $sub = if ($r.Base -eq '') { $rel } else { $rel.Substring($r.Base.Length + 1) }
        if ($r.DirOnly) {
            # A dir-only pattern (trailing '/') matches a path iff it matches a *directory* on that
            # path: the leaf only when IsDir, or any proper ancestor directory (always a directory
            # because something lives under it). Test each directory candidate; the rule's own
            # '(?:/.*)?$' tail lets an ancestor match cover everything beneath it.
            $matched = $false
            $segments = $sub -split '/'
            $ancestorCount = $segments.Count - 1   # proper ancestor directories of the leaf
            $limit = if ($IsDir) { $segments.Count } else { $ancestorCount }
            for ($k = 1; $k -le $limit; $k++) {
                $candidate = ($segments[0..($k - 1)] -join '/')
                if ($candidate -match $r.Regex) { $matched = $true; break }
            }
            if ($matched) { $ignored = -not $r.Negation }
        }
        elseif ($sub -match $r.Regex) { $ignored = -not $r.Negation }
    }
    return $ignored
}

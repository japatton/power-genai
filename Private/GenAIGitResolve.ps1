function Resolve-GenAIGitId {
    <# .SYNOPSIS Resolve a full or abbreviated id to a full loose-object id (or $null). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $id = $Id.ToLowerInvariant()
    if ($id -notmatch '^[0-9a-f]{4,40}$') { throw "Invalid object id '$Id'." }
    if ($id.Length -eq 40) { return $id }
    $dir = Join-Path $RepoPath ".git\objects\$($id.Substring(0,2))"
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    $rest = $id.Substring(2)
    $matches = @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name.StartsWith($rest) })
    if ($matches.Count -eq 0) { return $null }
    if ($matches.Count -gt 1) { throw "Ambiguous object id '$Id' ($($matches.Count) matches)." }
    return $id.Substring(0, 2) + $matches[0].Name
}

function Get-GenAIGitObject {
    <# .SYNOPSIS Fetch a git object (@{ Type; Content }) by full/abbreviated id from the loose store. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $full = Resolve-GenAIGitId -RepoPath $RepoPath -Id $Id
    if ($full) {
        $loose = Read-GenAIGitLooseObject -RepoPath $RepoPath -Id $full
        if ($loose) { return $loose }
    }
    # Phase 1b extension point: search packfiles here before failing.
    throw "Git object not found: '$Id'."
}

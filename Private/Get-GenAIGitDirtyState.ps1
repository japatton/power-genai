# Private/Get-GenAIGitDirtyState.ps1
function Get-GenAIGitDirtyState {
    <# .SYNOPSIS Whether a repo has uncommitted changes; cached per path with a 30s TTL. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    if ([string]::IsNullOrWhiteSpace($RepoPath)) { return $false }
    if (-not $script:genAIGitDirtyCache) { $script:genAIGitDirtyCache = @{} }
    $now = Get-Date
    $hit = $script:genAIGitDirtyCache[$RepoPath]
    if ($hit -and $hit.At -and (($now - $hit.At).TotalSeconds -lt 30)) { return [bool]$hit.Dirty }
    $dirty = $false
    try {
        if ((Test-GenAIGitRepo -RepoPath $RepoPath).IsRepo) {
            $st = Get-GenAIGitStatus -RepoPath $RepoPath
            $dirty = (@($st.Staged).Count + @($st.Unstaged).Count + @($st.Untracked).Count) -gt 0
        }
    } catch { $dirty = $false }
    $script:genAIGitDirtyCache[$RepoPath] = @{ At = $now; Dirty = $dirty }
    return $dirty
}

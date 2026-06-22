function Get-GenAISkillContext {
    <#
    .SYNOPSIS
        Returns read-only local context for an allowlisted context name (used by skills).
    .DESCRIPTION
        A skill's frontmatter may name a 'context' source so the REPL gathers local data to attach to
        the prompt. Only a FIXED allowlist of safe, read-only collectors is honoured - a SKILL.md can
        pick one but can NEVER run an arbitrary command (the collectors are hardcoded here, not taken
        from the file). Unknown or 'none' returns an empty string. This keeps drop-in skills safe and
        consistent with the IL5 rule that only human-authored, vetted commands run locally.

        The git collectors use the pure-PowerShell git engine (no git.exe) scoped to the active
        session's working directory ($script:genAISessionWorkingDir, falling back to the current
        location); repo-tree enumerates from the same directory. Each git collector returns '' when
        that directory is not a repository and never throws.
    .PARAMETER Name
        The context source: 'git-diff-staged', 'git-diff', 'git-status', 'repo-tree', or 'none'.
    .EXAMPLE
        $ctx = Get-GenAISkillContext -Name 'git-diff-staged'
    .NOTES
        PowerShell 7.6+. Private (not exported). The git/file collectors are thin and untested
        in CI (like the triage collectors); the allowlist dispatch itself is tested.
    #>
    [CmdletBinding()]
    param([string]$Name = 'none')

    $repo = [string]$script:genAISessionWorkingDir
    if ([string]::IsNullOrWhiteSpace($repo)) { $repo = (Get-Location).Path }

    switch (([string]$Name).Trim().ToLower()) {
        'git-status' {
            try {
                if (-not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) { return '' }
                $st = Get-GenAIGitStatus -RepoPath $repo
                return (((Format-GenAIGitStatusLine -Status $st) | ForEach-Object { $_.Text }) -join "`n")
            } catch { return '' }
        }
        'git-diff' {
            try {
                if (-not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) { return '' }
                $st = Get-GenAIGitStatus -RepoPath $repo
                $sb = [System.Text.StringBuilder]::new()
                foreach ($p in (@($st.Unstaged) | ForEach-Object Path)) {
                    $d = Get-GenAIGitDiff -RepoPath $repo -Path $p
                    if (-not [string]::IsNullOrEmpty($d)) { [void]$sb.AppendLine("--- $p"); [void]$sb.AppendLine($d) }
                }
                return $sb.ToString()
            } catch { return '' }
        }
        'git-diff-staged' {
            try {
                if (-not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) { return '' }
                return (Get-GenAIGitStagedDiff -RepoPath $repo)
            } catch { return '' }
        }
        'repo-tree' {
            try {
                $files = Get-ChildItem -Path $repo -Recurse -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -notmatch '\\(\.git|node_modules|bin|obj|\.vs|\.worktrees)\\' } |
                    Select-Object -First 300
                $rel = $files | ForEach-Object { $_.FullName.Substring($repo.Length).TrimStart('\') }
                return ($rel -join "`n")
            } catch { return '' }
        }
        default { return '' }
    }
}

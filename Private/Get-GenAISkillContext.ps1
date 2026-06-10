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
    .PARAMETER Name
        The context source: 'git-diff-staged', 'git-diff', 'git-status', 'repo-tree', or 'none'.
    .EXAMPLE
        $ctx = Get-GenAISkillContext -Name 'git-diff-staged'
    .NOTES
        Windows PowerShell 5.1. Private (not exported). The git/file collectors are thin and untested
        in CI (like the triage collectors); the allowlist dispatch itself is tested.
    #>
    [CmdletBinding()]
    param([string]$Name = 'none')

    switch (([string]$Name).Trim().ToLower()) {
        'git-diff-staged' { try { return ((& git --no-pager diff --staged 2>$null) | Out-String) } catch { return '' } }
        'git-diff'        { try { return ((& git --no-pager diff 2>$null) | Out-String) } catch { return '' } }
        'git-status'      { try { return ((& git --no-pager status 2>$null) | Out-String) } catch { return '' } }
        'repo-tree' {
            try {
                $root = (Get-Location).Path
                $files = Get-ChildItem -Path $root -Recurse -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -notmatch '\\(\.git|node_modules|bin|obj|\.vs|\.worktrees)\\' } |
                    Select-Object -First 300
                $rel = $files | ForEach-Object { $_.FullName.Substring($root.Length).TrimStart('\') }
                return ($rel -join "`n")
            } catch { return '' }
        }
        default { return '' }
    }
}

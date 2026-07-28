function Get-GenAIMemoryStoreFile {
    <#
    .SYNOPSIS
        Every file the memory store OWNS, with its repo-relative path - the single definition of
        that set.
    .DESCRIPTION
        "What the store owns" is `*.md` anywhere under the memory repo, addressed by a repo-relative
        forward-slash path (git's own path spelling, and what Read-GenAIGitIndex returns).

        This exists as one function because that definition is load-bearing in two places that must
        agree exactly:

          - Save-GenAIMemoryHistoryPoint STAGES this set (and unstages every tracked path no longer
            in it), and
          - Restore-GenAIMemoryPrevious's dirty check, its PRUNE, and the prune's verification all
            walk the same set.

        It is also the ONLY mechanism that keeps the un-versioned recall-stats sidecar out of git
        history - the .gitignore at the repo root is decorative belt-and-braces for a user running a
        real `git add -A`, since staging here is always explicit-path. So if the stager's idea of the
        set ever drifted from the pruner's, the drift would silently break the sub-project's central
        invariant (Decision 1: recall statistics are never versioned) or, worse, have undo delete a
        file the stager never committed. Four independent re-derivations of one rule is exactly how
        that drift happens; there is now one.

        Filters to *.md deliberately: the store is explicitly hand-editable, and a user's own
        untracked-by-design notes.txt beside their facts is not store content.

        Emits its records normally, so callers MUST wrap the call in @() - deliberately NOT the
        leading-comma idiom, which would return one wrapped object and make every @() call site
        report a count of 1 (the convention the memory helpers all follow).
    .PARAMETER RepoPath
        The memory repo root (Get-GenAIMemoryPath -Scope root).
    .EXAMPLE
        $paths = @(Get-GenAIMemoryStoreFile -RepoPath $repo | ForEach-Object { $_.Path })
    .OUTPUTS
        One record per file: FullName (absolute), Path (repo-relative, forward slashes), Name.
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the filesystem only; never throws (a missing
        or unreadable repo yields an empty set).
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory = $true)][string]$RepoPath
    )

    $base = [string]$RepoPath
    return @(Get-ChildItem -LiteralPath $base -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue |
        ForEach-Object {
            [pscustomobject]@{
                FullName = $_.FullName
                Name     = $_.Name
                Path     = $_.FullName.Substring($base.Length).TrimStart('\', '/') -replace '\\', '/'
            }
        })
}

function Save-GenAIMemoryHistoryPoint {
    <#
    .SYNOPSIS
        Commits the current state of the memory store, so the change is recoverable.
    .DESCRIPTION
        The single chokepoint every memory mutation goes through. Syncs the index to what is on disk
        - stages every *.md that exists, unstages every tracked path that no longer does - then
        commits.

        It syncs rather than staging a caller-supplied path on purpose. The store is explicitly
        hand-editable, so staging only our own path would leave a hand edit uncommitted forever, and
        the next /memory undo would silently revert it. Syncing costs ~200ms on a 60-fact store vs
        ~50ms, and only ever runs on human-initiated actions - never on the per-turn recall path.

        The recall-stats sidecar is never staged: it changes nearly every turn, and versioning it
        would bury the real content changes that make /memory undo meaningful.

        No-op guard: after syncing, the resulting tree is compared against HEAD's tree (both
        already-existing engine primitives - ConvertTo-GenAIGitTree and the commit object HEAD
        points at - are reused as-is; no tree-building logic is duplicated here). An identical tree
        means nothing changed, so no commit is made and '' is returned. This matters because Task 4
        makes every memory write call this function, /remember's "re-remember the same text" refresh
        path rewrites identical content, and /memory undo reverts exactly one commit per invocation -
        a history padded with no-op commits would force repeated undos to reach the change a user
        actually cares about. A repo with no HEAD yet (first-ever call) has nothing to compare
        against, so it always commits when there is content to record. If the comparison itself
        cannot be completed for any reason, this falls back to committing rather than silently
        skipping - losing a commit is worse than an extra one.

        Zero-file guard: a store with no *.md files anywhere has nothing content-bearing to record.
        On the very first-ever call (no HEAD yet) this returns '' instead of minting a meaningless
        empty-tree commit. Once HEAD exists, deleting every remaining fact is a real, recordable
        change (the tree goes from non-empty to empty) and still produces a commit - the same
        tree-comparison logic above already gets this right, since HEAD's tree is non-empty in that
        case.

        NEVER throws, and returns '' instead. History is protective, not essential; a failed commit
        must not abort or corrupt a memory write the user already asked for.
    .PARAMETER Message
        Commit subject, e.g. "remember: pester-pin (workspace, human)".
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        Save-GenAIMemoryHistoryPoint -Message "rm: stale-note (global, human)"
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Commits an already-completed memory write; failures are swallowed by design.')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Root
    )

    try {
        if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_MEMORY_GIT)) { return '' }
        if (-not (Initialize-GenAIMemoryRepo -Root $Root)) { return '' }

        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        # Get-GenAIMemoryStoreFile is the ONE definition of "what the store owns" - shared with
        # Restore-GenAIMemoryPrevious's dirty check and prune, so the stager and the pruner can
        # never drift apart. It is also what keeps the recall-stats sidecar out of history.
        $onDisk = @(Get-GenAIMemoryStoreFile -RepoPath $repo | ForEach-Object { $_.Path })

        if ($onDisk.Count -gt 0) { Add-GenAIGitFile -RepoPath $repo -Path $onDisk }

        $tracked = @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path })
        $live = [System.Collections.Generic.HashSet[string]]::new([string[]]$onDisk, [System.StringComparer]::Ordinal)
        $gone = @($tracked | Where-Object { -not $live.Contains($_) })
        if ($gone.Count -gt 0) { Remove-GenAIGitFile -RepoPath $repo -Path $gone }

        $entries = @(Read-GenAIGitIndex -RepoPath $repo)
        $newTree = ConvertTo-GenAIGitTree -RepoPath $repo -Entries $entries

        $skip = $false
        try {
            $head = Get-GenAIGitHead -RepoPath $repo
            if ($head.Id) {
                $headCommit = Get-GenAIGitObject -RepoPath $repo -Id $head.Id
                $headTree = (ConvertFrom-GenAIGitCommit -Content $headCommit.Content).Tree
                if ($headTree -eq $newTree) { $skip = $true }
            } elseif ($entries.Count -eq 0) {
                # Unborn repo (no commits yet) with nothing tracked: there is no content-bearing
                # change to record, so don't mint a meaningless empty-tree first commit.
                $skip = $true
            }
        } catch {
            # Comparison failed; proceed to commit rather than silently skip - losing a commit is
            # worse than an extra one.
            $skip = $false
        }

        if ($skip) { return '' }

        return [string](New-GenAIGitCommit -RepoPath $repo -Message $Message)
    } catch {
        return ''
    }
}

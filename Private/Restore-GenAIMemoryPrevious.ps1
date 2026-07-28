function Restore-GenAIMemoryPrevious {
    <#
    .SYNOPSIS
        Reverts the most recent change to the memory store.
    .DESCRIPTION
        Checkpoints any uncommitted store content, restores the parent commit's tree, PRUNES files
        the restore leaves behind, commits the result, and refreshes the in-memory store.

        The store is explicitly hand-editable (CLAUDE.md), so a revert must never destroy content
        that was never committed. Before touching anything, the working tree is checked for
        uncommitted changes - scoped to *.md content only (the same scope Save-GenAIMemoryHistoryPoint
        commits), by comparing on-disk *.md blob hashes to HEAD's tree directly, NOT via
        Get-GenAIGitStatus/Get-GenAIGitWorkingFile: those report on every non-ignored file in the
        repo, and the store's OWN untracked-by-design files (.gitignore itself, a hand-dropped
        notes.txt) would then look "dirty" on every single call, checkpoint-committing a spurious
        no-op and burying real history under noise. If genuinely dirty, the *.md content is
        checkpoint-committed FIRST via the same Save-GenAIMemoryHistoryPoint chokepoint every other
        write goes through. Only after that checkpoint is confirmed clean does the function proceed
        - if the checkpoint attempt still leaves the tree dirty (e.g. Save-GenAIMemoryHistoryPoint's
        own no-op guard misfiring, or a file it can't stage), the whole operation refuses rather than
        revert over unrecoverable content. The commit to revert is resolved from the git log
        captured BEFORE the checkpoint - taking the log afterward would make the checkpoint commit
        itself look like "the last change" and undo would revert the checkpoint instead of the
        user's actual last change.

        When POWERGENAI_NO_MEMORY_GIT is set, this refuses outright: Save-GenAIMemoryHistoryPoint is
        a no-op under that flag, so any work done while it was set has no commit to fall back to,
        and a revert would land on a state that predates an unknown amount of unrecorded work -
        worse than doing nothing.

        The prune is not optional. Restore-GenAIGitTree rewrites tracked content but does NOT delete
        files added since the restored commit, so without it, undoing a creation would leave the new
        file on disk AND in the listing - undo would silently appear to do nothing in its single most
        common case. Read-GenAIGitIndex after the restore is authoritative for what should survive.
        Because Remove-Item during the prune uses -ErrorAction SilentlyContinue (a file locked by an
        editor or AV on the IL5/Windows target must not abort the whole operation), the prune's
        result is verified afterward - if anything that should be gone survived, this reports
        Undone=$false rather than a false success.

        Once the disk state (restore + prune) is committed, that change is durable regardless of what
        happens next. A subsequent failure to refresh the in-memory cache is reported as
        Undone=$true with a Reason explaining the cache is stale (the disk change already
        succeeded - reporting failure here would make the user think nothing happened when their
        data was, in fact, already reverted). The equivalent failure earlier - Read-GenAIGitIndex (or
        anything else) throwing before the revert is committed - falls through to the outer
        catch and correctly reports Undone=$false: nothing was committed yet, so no durable change
        exists to claim credit for; the next write (or the next undo attempt) will checkpoint
        whatever partial state was left, so nothing is lost even then.

        The undo is itself a commit, so undo-of-undo works and history stays append-only. Its
        commit-message subject collapses rather than re-wraps when the commit being reverted is
        ITSELF an undo: nesting "undo: revert X (undo: revert Y (...))" grows without bound across
        repeated toggles and becomes unreadable in /memory history and the undo confirm prompt.

        The cache refresh is required by CLAUDE.md: skipping it leaves the standing prompt serving
        facts that no longer exist on disk.

        NEVER throws; reports @{ Undone; Subject; Reason; Checkpoint } instead. Checkpoint is the
        short sha of the pre-revert checkpoint commit when one was needed, else ''.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        $r = Restore-GenAIMemoryPrevious
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Confirmed by the caller; failures are swallowed by design.')]
    [CmdletBinding()]
    param([string]$Root)

    # Scoped to *.md content only - matches exactly what Save-GenAIMemoryHistoryPoint would commit,
    # so a store-owned non-md file (.gitignore, a hand-dropped notes.txt) is never mistaken for
    # uncommitted work.
    function Test-GenAIMemoryTreeDirty {
        param([Parameter(Mandatory)][string]$RepoPath)
        $headMd = @{}
        $head = Get-GenAIGitHead -RepoPath $RepoPath
        if ($head.Id) {
            $headCommit = ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $RepoPath -Id $head.Id).Content
            $treeObj = Get-GenAIGitObject -RepoPath $RepoPath -Id $headCommit.Tree
            # An empty tree (the store had zero files at HEAD, e.g. the last fact was just deleted)
            # has zero-length content. Expand-GenAIGitTree hands that straight to
            # ConvertFrom-GenAIGitTree, whose -Content is a Mandatory [byte[]] - PowerShell's binder
            # rejects an explicit zero-length array argument for a Mandatory array parameter, so an
            # empty tree must be short-circuited here (zero entries) rather than handed off.
            if ($treeObj.Content -and $treeObj.Content.Length -gt 0) {
                foreach ($e in @(Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $headCommit.Tree)) {
                    if ($e.Path -like '*.md') { $headMd[$e.Path] = $e.Id }
                }
            }
        }
        $onDiskMd = @{}
        foreach ($f in @(Get-ChildItem -LiteralPath $RepoPath -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($RepoPath.Length).TrimStart('\', '/') -replace '\\', '/'
            $onDiskMd[$rel] = Get-GenAIGitObjectId -Type 'blob' -Content ([System.IO.File]::ReadAllBytes($f.FullName))
        }
        if ($onDiskMd.Count -ne $headMd.Count) { return $true }
        foreach ($k in $onDiskMd.Keys) {
            if (-not $headMd.ContainsKey($k) -or $headMd[$k] -ne $onDiskMd[$k]) { return $true }
        }
        return $false
    }

    $out = @{ Undone = $false; Subject = ''; Reason = ''; Checkpoint = '' }
    try {
        if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_MEMORY_GIT)) {
            $out.Reason = 'memory history is disabled (POWERGENAI_NO_MEMORY_GIT); nothing trustworthy to revert to'
            return $out
        }

        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        # Captured BEFORE any checkpoint commit below, so the commit we revert is the user's last
        # REAL change, not a checkpoint we are about to create on top of it.
        $log = @(Get-GenAIGitLog -RepoPath $repo)
        if ($log.Count -lt 2) { $out.Reason = 'nothing to undo'; return $out }

        $target = $log[0]
        $parent = $log[1]
        $targetSubject = (([string]$target.Message) -split "`n")[0].Trim()
        $out.Subject = $targetSubject

        # Checkpoint uncommitted store content FIRST. Restore-GenAIGitTree does not preserve it and
        # the prune below actively deletes files it doesn't recognize - without this, undo would
        # destroy hand edits/hand-created facts that were never committed and have no git object to
        # recover them from.
        $dirty = Test-GenAIMemoryTreeDirty -RepoPath $repo
        if ($dirty) {
            $checkpointId = Save-GenAIMemoryHistoryPoint -Message 'checkpoint: uncommitted store changes before /memory undo' -Root $Root
            $stillDirty = Test-GenAIMemoryTreeDirty -RepoPath $repo
            if ([string]::IsNullOrEmpty($checkpointId) -or $stillDirty) {
                $out.Reason = 'uncommitted store changes could not be checkpointed; refusing to revert to avoid losing them'
                return $out
            }
            $out.Checkpoint = ([string]$checkpointId).Substring(0, 7)
        }

        Restore-GenAIGitTree -RepoPath $repo -Id $parent.Id | Out-Null

        # Prune: the engine restores content but never deletes. Anything on disk that the restored
        # index does not know about was added after the commit we are reverting.
        $keep = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($e in @(Read-GenAIGitIndex -RepoPath $repo)) { [void]$keep.Add([string]$e.Path) }
        foreach ($f in @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/'
            if (-not $keep.Contains($rel)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
        }

        # Verify the prune actually took. Remove-Item's -ErrorAction SilentlyContinue above swallows
        # a failure (a file locked by an editor or AV is the realistic IL5/Windows trigger), and a
        # half-pruned tree must never be reported as a successful undo.
        $leftover = @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
                $rel = $_.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/'
                -not $keep.Contains($rel)
            })
        if ($leftover.Count -gt 0) {
            $out.Reason = "prune incomplete: could not remove $($leftover.Count) file(s), e.g. '$($leftover[0].Name)'"
            return $out
        }

        # Collapse the subject instead of re-wrapping it: nesting "undo: revert X (undo: revert Y
        # (...))" grows without bound across repeated toggles and becomes unreadable in /memory
        # history and the confirm prompt.
        $wrapDesc = if ($targetSubject -match '^undo: ') { 'redo of previous undo' } else { $targetSubject }
        $commitId = Save-GenAIMemoryHistoryPoint -Message "undo: revert $(([string]$target.Id).Substring(0,7)) ($wrapDesc)" -Root $Root
        if ([string]::IsNullOrEmpty($commitId)) {
            $out.Reason = 'restore applied, but the undo could not be committed - history may not reflect this change'
            return $out
        }

        # The disk change (checkpoint + restore + prune + commit) is already durable at this point.
        # A cache-refresh failure is a stale-prompt warning, not a reason to tell the user nothing
        # happened - the revert already succeeded on disk.
        try {
            Import-GenAIMemoryStore -WorkingDir ([string]$script:genAISessionWorkingDir) -Root $Root
        } catch {
            $out.Undone = $true
            $out.Reason = "reverted on disk, but the in-memory cache could not refresh ($($_.Exception.Message)) - run /reload"
            return $out
        }

        $out.Undone = $true
        return $out
    } catch {
        $out.Reason = $_.Exception.Message
        return $out
    }
}

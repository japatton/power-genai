function Restore-GenAIMemoryPrevious {
    <#
    .SYNOPSIS
        Reverts the most recent change to the memory store.
    .DESCRIPTION
        Checkpoints any uncommitted store content, restores the parent commit's tree, PRUNES files
        the restore leaves behind, commits the result, and refreshes the in-memory store.

        The commit to revert is resolved by Resolve-GenAIMemoryUndoTarget - the SAME resolver the
        /memory undo confirm prompt calls to name that commit before asking y/N. Two independent
        lookups (a raw peek at HEAD for the prompt vs. this function's own checkpoint-skipping
        resolution) previously could name and revert DIFFERENT commits whenever a checkpoint sat at
        HEAD - the wrong text on a destructive confirm gate, since the gate exists for informed
        consent. Now there is exactly one place that decides "what would be reverted", and both the
        prompt and the action read from it.

        The store is explicitly hand-editable (CLAUDE.md), so a revert must never destroy content
        that was never committed. Before touching anything, the working tree is checked for
        uncommitted changes - scoped to *.md content only (the same scope Save-GenAIMemoryHistoryPoint
        commits), by comparing on-disk *.md blob hashes to HEAD's tree directly, NOT via
        Get-GenAIGitStatus/Get-GenAIGitWorkingFile: those report on every non-ignored file in the
        repo, and the store's OWN untracked-by-design files (.gitignore itself, a hand-dropped
        notes.txt) would then look "dirty" on every single call, checkpoint-committing a spurious
        no-op and burying real history under noise. If genuinely dirty, the *.md content is
        checkpoint-committed FIRST via the same Save-GenAIMemoryHistoryPoint chokepoint every other
        write goes through, tagged with a machine-readable marker (Get-GenAIMemoryUndoCheckpointMessage
        / Test-GenAIMemoryUndoCheckpointCommit - not a fuzzy subject-text match) so it can be reliably
        recognized as bookkeeping later, by both this function's own target resolution AND
        Resolve-GenAIMemoryUndoTarget's. Only after that checkpoint is confirmed clean does the
        function proceed - if the checkpoint attempt still leaves the tree dirty (e.g.
        Save-GenAIMemoryHistoryPoint's own no-op guard misfiring, or a file it can't stage), the whole
        operation refuses rather than revert over unrecoverable content. Its short sha is recorded in
        the result's Checkpoint field the instant the commit lands - BEFORE that refusal check - so a
        checkpoint that was actually taken is never silently unreported just because what happened
        next failed.

        The prune is not optional. Restore-GenAIGitTree rewrites tracked content but does NOT delete
        files added since the restored commit, so without it, undoing a creation would leave the new
        file on disk AND in the listing - undo would silently appear to do nothing in its single most
        common case. Read-GenAIGitIndex after the restore is authoritative for what should survive.

        The point of no return is the Restore-GenAIGitTree CALL ITSELF, not its return: the engine
        writes every blob to disk before writing the index (Private/GenAIGitCheckout.ps1), so even a
        THROW partway through that call can leave real content already rewritten on disk. Because of
        that, Restore-GenAIGitTree is invoked INSIDE the same warnings-collecting region as the prune
        and the commit, not before it - a mid-restore IO failure gets exactly the same
        success-with-a-warning treatment as a failed prune, deliberately WITHOUT trying to tell "threw
        before touching anything" apart from "threw halfway" (that distinction is not knowable
        cheaply, and over-reporting a possible change is far safer than under-reporting a real one).
        Anything wrong in that region (the restore, the prune, its verification, the undo's own
        commit) is reported as success-with-a-warning (Undone=$true with a Reason describing what's
        incomplete and pointing at /memory list), NEVER as Undone=$false: telling the user nothing
        happened when their data may already have changed is worse than an accurate warning. The
        cache refresh always runs regardless of what happened above it - refreshing is always safe,
        since it only re-reads disk - so the standing prompt matches whatever ended up on disk rather
        than staying silently stale.

        Undone=$false is reserved for the paths where nothing on disk was rewritten by THIS call:
        Resolve-GenAIMemoryUndoTarget's own two refusals (POWERGENAI_NO_MEMORY_GIT disables history;
        fewer than two non-checkpoint-skipped commits, "nothing to undo"), this function's own
        checkpoint-refusal (uncommitted content could not be safely checkpointed, so reverting would
        risk it - Restore-GenAIGitTree is never reached in that case), and the outer catch, for
        anything that throws before the warnings-collecting region is even entered (e.g. resolving the
        repo path itself, or the checkpoint machinery, none of which touch the *target* content).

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
            foreach ($e in @(Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $headCommit.Tree)) {
                if ($e.Path -like '*.md') { $headMd[$e.Path] = $e.Id }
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
        # The one shared resolver - also used by the /memory undo confirm prompt - so the commit
        # named to the user and the commit reverted are provably the same.
        $resolved = Resolve-GenAIMemoryUndoTarget -Root $Root
        if (-not $resolved.Ok) { $out.Reason = $resolved.Reason; return $out }

        $repo = $resolved.Repo
        $target = $resolved.Target
        $parent = $resolved.Parent
        $targetSubject = $resolved.Subject
        $out.Subject = $targetSubject

        # Checkpoint uncommitted store content FIRST. Restore-GenAIGitTree does not preserve it and
        # the prune below actively deletes files it doesn't recognize - without this, undo would
        # destroy hand edits/hand-created facts that were never committed and have no git object to
        # recover them from.
        $dirty = Test-GenAIMemoryTreeDirty -RepoPath $repo
        if ($dirty) {
            $checkpointId = Save-GenAIMemoryHistoryPoint -Message (Get-GenAIMemoryUndoCheckpointMessage) -Root $Root
            # Recorded as soon as we know a checkpoint commit landed - BEFORE the refusal check below
            # - so a checkpoint that was actually taken is never silently unreported just because the
            # stillDirty check that follows also fails.
            if (-not [string]::IsNullOrEmpty($checkpointId)) {
                $out.Checkpoint = ([string]$checkpointId).Substring(0, 7)
            }
            $stillDirty = Test-GenAIMemoryTreeDirty -RepoPath $repo
            if ([string]::IsNullOrEmpty($checkpointId) -or $stillDirty) {
                $out.Reason = 'uncommitted store changes could not be checkpointed; refusing to revert to avoid losing them'
                return $out
            }
        }

        # From here on, disk MAY already be rewritten - Restore-GenAIGitTree writes blobs before the
        # index, so even a throw from the call itself can leave real content on disk. Everything in
        # this region is reported as success-with-a-warning, never Undone=$false: we deliberately do
        # not try to tell "threw before touching anything" apart from "threw halfway" (not knowable
        # cheaply), and over-reporting a possible change beats under-reporting a real one.
        $warnings = [System.Collections.Generic.List[string]]::new()
        try {
            Restore-GenAIGitTree -RepoPath $repo -Id $parent.Id | Out-Null

            # Prune: the engine restores content but never deletes. Anything on disk that the
            # restored index does not know about was added after the commit we are reverting.
            $keep = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($e in @(Read-GenAIGitIndex -RepoPath $repo)) { [void]$keep.Add([string]$e.Path) }
            foreach ($f in @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue)) {
                $rel = $f.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/'
                if (-not $keep.Contains($rel)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
            }

            # Verify the prune actually took. Remove-Item's -ErrorAction SilentlyContinue above
            # swallows a failure (a file locked by an editor or AV is the realistic IL5/Windows
            # trigger).
            $leftover = @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
                    $rel = $_.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/'
                    -not $keep.Contains($rel)
                })
            if ($leftover.Count -gt 0) {
                $warnings.Add("prune incomplete: could not remove $($leftover.Count) file(s), e.g. '$($leftover[0].Name)'")
            }

            # Collapse the subject instead of re-wrapping it: nesting "undo: revert X (undo: revert Y
            # (...))" grows without bound across repeated toggles and becomes unreadable in /memory
            # history and the confirm prompt.
            $wrapDesc = if ($targetSubject -match '^undo: ') { 'redo of previous undo' } else { $targetSubject }
            $commitId = Save-GenAIMemoryHistoryPoint -Message "undo: revert $(([string]$target.Id).Substring(0,7)) ($wrapDesc)" -Root $Root
            if ([string]::IsNullOrEmpty($commitId)) {
                $warnings.Add('the undo could not be committed - history may not reflect this change')
            }
        } catch {
            $warnings.Add("the restore may be incomplete - check /memory list ($($_.Exception.Message))")
        }

        # The cache refresh always runs, regardless of what happened above - it only re-reads disk,
        # so it is always safe, and the standing prompt must match whatever ended up on disk rather
        # than staying silently stale.
        try {
            Import-GenAIMemoryStore -WorkingDir ([string]$script:genAISessionWorkingDir) -Root $Root
        } catch {
            $warnings.Add("the in-memory cache could not refresh ($($_.Exception.Message)) - run /reload")
        }

        $out.Undone = $true
        if ($warnings.Count -gt 0) { $out.Reason = $warnings -join '; ' }
        return $out
    } catch {
        $out.Reason = $_.Exception.Message
        return $out
    }
}

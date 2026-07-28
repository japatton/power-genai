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
        write goes through, tagged with a machine-readable marker (not a fuzzy subject-text match) so
        it can be reliably recognized as bookkeeping later. Only after that checkpoint is confirmed
        clean does the function proceed - if the checkpoint attempt still leaves the tree dirty (e.g.
        Save-GenAIMemoryHistoryPoint's own no-op guard misfiring, or a file it can't stage), the whole
        operation refuses rather than revert over unrecoverable content. Its short sha is recorded in
        the result's Checkpoint field the instant the commit lands - BEFORE that refusal check - so a
        checkpoint that was actually taken is never silently unreported just because what happened
        next failed.

        The commit to revert is resolved from the git log captured BEFORE the checkpoint - taking the
        log afterward would make the checkpoint commit itself look like "the last change" and undo
        would revert the checkpoint instead of the user's actual last change. That resolution also
        SKIPS any leading checkpoint commits already sitting at HEAD (left behind by a previous undo
        attempt that checkpointed successfully but then failed further down): a checkpoint is
        bookkeeping, never a user change, and must never become the effective "thing being undone" -
        otherwise undo would revert the checkpoint and the user's real last change would never be
        reached.

        When POWERGENAI_NO_MEMORY_GIT is set, this refuses outright: Save-GenAIMemoryHistoryPoint is
        a no-op under that flag, so any work done while it was set has no commit to fall back to,
        and a revert would land on a state that predates an unknown amount of unrecorded work -
        worse than doing nothing.

        The prune is not optional. Restore-GenAIGitTree rewrites tracked content but does NOT delete
        files added since the restored commit, so without it, undoing a creation would leave the new
        file on disk AND in the listing - undo would silently appear to do nothing in its single most
        common case. Read-GenAIGitIndex after the restore is authoritative for what should survive.

        Once Restore-GenAIGitTree has run, disk already differs from the pre-undo state - that change
        is the point of no return. Everything from there on (the prune, its verification, the undo's
        own commit, the cache refresh) is reported as success-with-a-warning
        (Undone=$true with a Reason describing what's incomplete), NEVER as Undone=$false: telling the
        user nothing happened when their data has, in fact, already changed is worse than an accurate
        warning. The cache refresh always runs regardless of what happened above it, so the standing
        prompt matches whatever ended up on disk rather than staying silently stale. Undone=$false is
        reserved for the two guards where nothing on disk changed at all: the POWERGENAI_NO_MEMORY_GIT
        refusal and the fewer-than-two-commits ("nothing to undo") guard - plus the outer catch, for
        the case where Restore-GenAIGitTree itself (or anything before it) throws and disk was never
        touched by this call.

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

    # A fixed, machine-readable token embedded in a checkpoint commit's message (as a second line,
    # never the subject a human reads in /memory history or the confirm prompt). Matching on this
    # exact token - rather than a fuzzy prefix test on the human-readable subject - means a user's
    # OWN /remember note that happens to start with "checkpoint:" is never mistaken for undo's own
    # bookkeeping.
    $checkpointMarker = '[genai-undo-checkpoint]'
    $checkpointMessage = "checkpoint: uncommitted store changes before /memory undo`n`n$checkpointMarker"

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
        if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_MEMORY_GIT)) {
            $out.Reason = 'memory history is disabled (POWERGENAI_NO_MEMORY_GIT); nothing trustworthy to revert to'
            return $out
        }

        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        # Captured BEFORE any checkpoint commit below, so the commit we revert is the user's last
        # REAL change, not a checkpoint we are about to create on top of it.
        $log = @(Get-GenAIGitLog -RepoPath $repo)

        # Skip any leading checkpoint commits when resolving what to revert - a checkpoint left at
        # HEAD by a previous undo attempt that checkpointed successfully but then failed further
        # down is bookkeeping, not a user change, and must never become "the thing being undone".
        $targetIndex = 0
        while ($targetIndex -lt $log.Count -and ([string]$log[$targetIndex].Message) -match [regex]::Escape($checkpointMarker)) {
            $targetIndex++
        }
        if (($targetIndex + 1) -ge $log.Count) { $out.Reason = 'nothing to undo'; return $out }

        $target = $log[$targetIndex]
        $parent = $log[$targetIndex + 1]
        $targetSubject = (([string]$target.Message) -split "`n")[0].Trim()
        $out.Subject = $targetSubject

        # Checkpoint uncommitted store content FIRST. Restore-GenAIGitTree does not preserve it and
        # the prune below actively deletes files it doesn't recognize - without this, undo would
        # destroy hand edits/hand-created facts that were never committed and have no git object to
        # recover them from.
        $dirty = Test-GenAIMemoryTreeDirty -RepoPath $repo
        if ($dirty) {
            $checkpointId = Save-GenAIMemoryHistoryPoint -Message $checkpointMessage -Root $Root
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

        Restore-GenAIGitTree -RepoPath $repo -Id $parent.Id | Out-Null

        # From here on, disk has already been rewritten by the revert - the point of no return. Any
        # further problem is reported as success-with-a-warning, never Undone=$false: the user's data
        # has already changed, and reporting failure here would tell them nothing happened.
        $warnings = [System.Collections.Generic.List[string]]::new()
        try {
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
            $warnings.Add($_.Exception.Message)
        }

        # The cache refresh always runs, regardless of what happened above, so the standing prompt
        # matches whatever ended up on disk rather than staying silently stale.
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

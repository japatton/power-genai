$script:GenAIMemoryUndoCheckpointMarker = '[genai-undo-checkpoint]'

function Get-GenAIMemoryUndoCheckpointMessage {
    <#
    .SYNOPSIS
        The commit message Restore-GenAIMemoryPrevious uses for its own pre-revert checkpoint.
    .DESCRIPTION
        The human-readable subject (what /memory history and the undo confirm prompt show) is fixed,
        with a machine-readable marker token appended as a SECOND line - never part of the subject -
        so Test-GenAIMemoryUndoCheckpointCommit can recognize it reliably. Matching on this exact
        token, rather than a fuzzy prefix test on the subject, means a user's own /remember note that
        happens to start with "checkpoint:" is never mistaken for undo's own bookkeeping.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure - returns a literal string.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    return "checkpoint: uncommitted store changes before /memory undo`n`n$script:GenAIMemoryUndoCheckpointMarker"
}

function Test-GenAIMemoryUndoCheckpointCommit {
    <#
    .SYNOPSIS
        Whether a commit message is one of Restore-GenAIMemoryPrevious's own checkpoints.
    .PARAMETER Message
        A commit's full message (as returned by Get-GenAIGitLog), not just its subject line.
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Message)
    if ([string]::IsNullOrEmpty($Message)) { return $false }
    return $Message -match [regex]::Escape($script:GenAIMemoryUndoCheckpointMarker)
}

function Get-GenAIMemoryCommitChange {
    <#
    .SYNOPSIS
        The store-relative paths whose content differs between two commits.
    .DESCRIPTION
        Compares the two commits' trees entry by entry and returns every path that was added,
        removed, or modified, sorted. This is what makes the /memory undo confirm gate able to state
        its real blast radius.

        It has to be computed rather than inferred from the commit subject, because the two are
        legitimately allowed to disagree: Save-GenAIMemoryHistoryPoint SYNCS the whole store on every
        mutation (so a hand edit is never left uncommitted and silently reverted later), while the
        subject names the one fact the user acted on. A hand edit made since the previous commit is
        therefore swept into the next "remember: X" commit - correct, and no data is at risk since
        undo-of-undo recovers it, but a gate that says "revert remember: X" while also reverting the
        user's edit to an unrelated fact is not informed consent. The gate must name what it does.

        Never throws: a comparison that cannot be completed yields an empty set, which callers read
        as "unknown" rather than "nothing changed" (a commit that changed nothing is impossible here
        - Save-GenAIMemoryHistoryPoint's no-op guard never mints one).
    .PARAMETER RepoPath
        The memory repo root.
    .PARAMETER CommitId
        The newer commit.
    .PARAMETER ParentId
        The commit to compare against (its parent).
    .EXAMPLE
        Get-GenAIMemoryCommitChange -RepoPath $repo -CommitId $t.Id -ParentId $p.Id
    .NOTES
        PowerShell 7.6+. Private (not exported). Read-only; never throws.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [AllowEmptyString()][string]$CommitId = '',
        [AllowEmptyString()][string]$ParentId = ''
    )

    try {
        # $repo is passed in rather than captured, so the reader is explicit about every input it
        # reads (and so a static analyzer can see the parameter is used).
        $readTree = {
            param([string]$repo, [string]$id)
            $map = @{}
            if (-not [string]::IsNullOrWhiteSpace($id)) {
                $commit = ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $repo -Id $id).Content
                foreach ($e in @(Expand-GenAIGitTree -RepoPath $repo -TreeId $commit.Tree)) {
                    $map[[string]$e.Path] = [string]$e.Id
                }
            }
            return $map
        }
        $before = & $readTree $RepoPath $ParentId
        $after = & $readTree $RepoPath $CommitId

        $paths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($k in @($before.Keys)) { [void]$paths.Add($k) }
        foreach ($k in @($after.Keys)) { [void]$paths.Add($k) }

        $changed = [System.Collections.Generic.List[string]]::new()
        foreach ($k in $paths) {
            $b = if ($before.ContainsKey($k)) { [string]$before[$k] } else { '' }
            $a = if ($after.ContainsKey($k)) { [string]$after[$k] } else { '' }
            if ($a -ne $b) { $changed.Add($k) }
        }
        return @($changed | Sort-Object)
    } catch {
        return @()
    }
}

function Resolve-GenAIMemoryUndoTarget {
    <#
    .SYNOPSIS
        Resolves which commit /memory undo would revert, without changing anything.
    .DESCRIPTION
        The SINGLE source of truth for "what would /memory undo revert" - both the /memory undo
        confirm prompt (which must NAME the commit before asking y/N) and Restore-GenAIMemoryPrevious
        itself (which must revert that SAME commit) call this, so there is exactly one place that
        decides the answer. Two independent lookups previously answered this question differently
        whenever a checkpoint commit sat at HEAD: the prompt peeked at the raw newest commit while the
        revert itself skipped leading checkpoints, so a user could be asked to confirm reverting one
        change and be told a DIFFERENT one was reverted - wrong text on a destructive confirm gate,
        which exists specifically for informed consent.

        Refuses (Ok=$false) when POWERGENAI_NO_MEMORY_GIT disables history (nothing trustworthy to
        revert to) or when there are fewer than two non-checkpoint-skipped commits ("nothing to
        undo"). Skips any leading checkpoint commits (Test-GenAIMemoryUndoCheckpointCommit) when
        picking the target, exactly as the revert itself must.

        Also reports WHICH FILES reverting would touch (Files), because the subject alone understates
        it. Save-GenAIMemoryHistoryPoint syncs the whole store on every mutation, so a hand edit made
        since the last commit rides along in the next "remember: X" commit - undoing that commit then
        reverts the hand edit too. Nothing is lost (undo is itself a commit, so undo-of-undo recovers
        it), but a destructive gate must describe its real scope, not just the one fact the subject
        names. Same lesson as the Target/Subject unification above, one level up.

        Read-only: never checkpoints, never restores, never commits, never refreshes the cache.

        NEVER throws; reports @{ Ok; Repo; Target; Parent; Subject; Files; Reason } instead.
        Target/Parent are the raw Get-GenAIGitLog records (Id/Message/...); Subject is Target's first
        message line; Files is the store-relative paths the revert would change, or empty when that
        could not be determined (never "nothing changed" - the no-op guard makes empty commits
        impossible).
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        $t = Resolve-GenAIMemoryUndoTarget
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [CmdletBinding()]
    param([string]$Root)

    $out = @{ Ok = $false; Repo = ''; Target = $null; Parent = $null; Subject = ''; Files = @(); Reason = ''; SkippedCheckpoints = 0 }
    try {
        if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_MEMORY_GIT)) {
            $out.Reason = 'memory history is disabled (POWERGENAI_NO_MEMORY_GIT); nothing trustworthy to revert to'
            return $out
        }

        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        $out.Repo = $repo
        $log = @(Get-GenAIGitLog -RepoPath $repo)

        # Skip any leading checkpoint commits - they are undo's own bookkeeping, not a user change,
        # and must never become the effective "thing being undone" (or "thing being confirmed").
        $targetIndex = 0
        while ($targetIndex -lt $log.Count -and (Test-GenAIMemoryUndoCheckpointCommit -Message ([string]$log[$targetIndex].Message))) {
            $targetIndex++
        }
        # Surfaced so the confirm prompt can EXPLAIN the skip. Silently reverting something other
        # than the entry at the top of /memory history is exactly the surprise this feature must not
        # produce, even though skipping is the correct behaviour.
        $out.SkippedCheckpoints = $targetIndex
        if (($targetIndex + 1) -ge $log.Count) { $out.Reason = 'nothing to undo'; return $out }

        $out.Target = $log[$targetIndex]
        $out.Parent = $log[$targetIndex + 1]
        $out.Subject = (([string]$out.Target.Message) -split "`n")[0].Trim()
        # What reverting would actually touch - see Get-GenAIMemoryCommitChange. Resolved HERE so the
        # confirm prompt and the revert read one answer, exactly as they do for Target/Subject.
        $out.Files = @(Get-GenAIMemoryCommitChange -RepoPath $repo `
            -CommitId ([string]$out.Target.Id) -ParentId ([string]$out.Parent.Id))
        $out.Ok = $true
        return $out
    } catch {
        $out.Reason = $_.Exception.Message
        return $out
    }
}

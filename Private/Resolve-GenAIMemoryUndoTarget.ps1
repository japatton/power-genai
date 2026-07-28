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

        Read-only: never checkpoints, never restores, never commits, never refreshes the cache.

        NEVER throws; reports @{ Ok; Repo; Target; Parent; Subject; Reason } instead. Target/Parent
        are the raw Get-GenAIGitLog records (Id/Message/...); Subject is Target's first message line.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        $t = Resolve-GenAIMemoryUndoTarget
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [CmdletBinding()]
    param([string]$Root)

    $out = @{ Ok = $false; Repo = ''; Target = $null; Parent = $null; Subject = ''; Reason = '' }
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
        if (($targetIndex + 1) -ge $log.Count) { $out.Reason = 'nothing to undo'; return $out }

        $out.Target = $log[$targetIndex]
        $out.Parent = $log[$targetIndex + 1]
        $out.Subject = (([string]$out.Target.Message) -split "`n")[0].Trim()
        $out.Ok = $true
        return $out
    } catch {
        $out.Reason = $_.Exception.Message
        return $out
    }
}

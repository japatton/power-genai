function Restore-GenAIMemoryPrevious {
    <#
    .SYNOPSIS
        Reverts the most recent change to the memory store.
    .DESCRIPTION
        Restores the parent commit's tree, PRUNES files the restore leaves behind, commits the result,
        and refreshes the in-memory store.

        The prune is not optional. Restore-GenAIGitTree rewrites tracked content but does NOT delete
        files added since the restored commit, so without it, undoing a creation would leave the new
        file on disk AND in the listing - undo would silently appear to do nothing in its single most
        common case. Read-GenAIGitIndex after the restore is authoritative for what should survive.

        The undo is itself a commit, so undo-of-undo works and history stays append-only.

        The cache refresh is required by CLAUDE.md: skipping it leaves the standing prompt serving
        facts that no longer exist on disk.

        NEVER throws; reports @{ Undone; Subject; Reason } instead.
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

    $out = @{ Undone = $false; Subject = ''; Reason = '' }
    try {
        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        $log = @(Get-GenAIGitLog -RepoPath $repo)
        if ($log.Count -lt 2) { $out.Reason = 'nothing to undo'; return $out }

        $target = $log[0]
        $parent = $log[1]
        $out.Subject = (([string]$target.Message) -split "`n")[0].Trim()

        Restore-GenAIGitTree -RepoPath $repo -Id $parent.Id | Out-Null

        # Prune: the engine restores content but never deletes. Anything on disk that the restored
        # index does not know about was added after the commit we are reverting.
        $keep = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($e in @(Read-GenAIGitIndex -RepoPath $repo)) { [void]$keep.Add([string]$e.Path) }
        foreach ($f in @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/'
            if (-not $keep.Contains($rel)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
        }

        Save-GenAIMemoryHistoryPoint -Message "undo: revert $(([string]$target.Id).Substring(0,7)) ($($out.Subject))" -Root $Root | Out-Null
        Import-GenAIMemoryStore -WorkingDir ([string]$script:genAISessionWorkingDir) -Root $Root
        $out.Undone = $true
        return $out
    } catch {
        $out.Reason = $_.Exception.Message
        return $out
    }
}

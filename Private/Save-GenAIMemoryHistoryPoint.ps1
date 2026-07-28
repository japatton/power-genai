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
        $onDisk = @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue |
            ForEach-Object { $_.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/' })

        if ($onDisk.Count -gt 0) { Add-GenAIGitFile -RepoPath $repo -Path $onDisk }

        $tracked = @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path })
        $live = [System.Collections.Generic.HashSet[string]]::new([string[]]$onDisk, [System.StringComparer]::Ordinal)
        $gone = @($tracked | Where-Object { -not $live.Contains($_) })
        if ($gone.Count -gt 0) { Remove-GenAIGitFile -RepoPath $repo -Path $gone }

        return [string](New-GenAIGitCommit -RepoPath $repo -Message $Message)
    } catch {
        return ''
    }
}

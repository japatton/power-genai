function Resolve-GenAISafeNamePath {
    <#
    .SYNOPSIS
        Resolves <Root>\<safe-name><Suffix>, falling back to a pre-Unicode legacy spelling on disk.
    .DESCRIPTION
        The single by-name resolution point for the session, task, checkpoint, and memory stores.
        Returns the CURRENT (Unicode-aware) sanitized path - except when that path does not exist and
        the path under the historical ASCII-only spelling DOES, in which case the legacy path is
        returned so a directory or file created before the Unicode change is still found instead of
        silently orphaned ('cafe-notes' with an accent used to land in 'caf-notes').

        Read-time fallback, never a rename: nothing is moved, created, or deleted here, so the
        behaviour is reversible and a downgrade keeps working. Deliberately applied to WRITE paths
        too (Save-GenAISession/Save-GenAITask/Save-GenAIMemory) - writing the new spelling while a
        legacy record exists would FORK one record into two files that both enumerate under the same
        display name, splitting a conversation history or double-listing a memory.

        The legacy spelling is computed, not guessed: when it equals the current one - true for
        EVERY all-ASCII name, which is nearly all of them - the function returns immediately and
        touches the filesystem zero times, so the common path is unchanged in behaviour and cost.
    .PARAMETER Root
        The store root the safe name is a child of (e.g. the Sessions registry dir).
    .PARAMETER Name
        The display name (session name, task name, memory name, or a working directory path).
    .PARAMETER Kind
        Which sanitizer to use: 'session' (default; sessions, checkpoints, memory) or 'task'.
    .PARAMETER Suffix
        Appended to the safe name before probing, for stores whose entry is a file rather than a
        directory (Save-GenAIMemory passes '.md').
    .EXAMPLE
        $dir = Resolve-GenAISafeNamePath -Root (Get-GenAISessionPath) -Name 'cafe-notes'
    .EXAMPLE
        $file = Resolve-GenAISafeNamePath -Root $scopeDir -Name $memory.Name -Suffix '.md'
    .NOTES
        PowerShell 7.6+. Private (not exported). NOT pure: probes with Test-Path only - it never
        creates, writes, moves, or removes anything.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Name,
        [ValidateSet('session', 'task')][string]$Kind = 'session',
        [string]$Suffix = ''
    )

    if ($Kind -eq 'task') {
        $current = ConvertTo-GenAITaskSafeName -Name $Name
        $legacy = ConvertTo-GenAITaskSafeName -Name $Name -Legacy
    } else {
        $current = ConvertTo-GenAISessionSafeName -Name $Name
        $legacy = ConvertTo-GenAISessionSafeName -Name $Name -Legacy
    }

    $currentPath = Join-Path $Root ($current + $Suffix)
    # All-ASCII names (the overwhelming majority) short-circuit here: no probe, no behaviour change.
    if ($legacy -eq $current) { return $currentPath }

    $legacyPath = Join-Path $Root ($legacy + $Suffix)
    if ((-not (Test-Path -LiteralPath $currentPath)) -and (Test-Path -LiteralPath $legacyPath)) {
        return $legacyPath
    }
    return $currentPath
}

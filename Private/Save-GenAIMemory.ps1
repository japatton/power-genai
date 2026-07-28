function Save-GenAIMemory {
    <#
    .SYNOPSIS
        Writes one memory record to the store and returns its file path.
    .DESCRIPTION
        Resolves the target file through Resolve-GenAIMemoryFilePath, creates its directory if
        needed, and writes it. Saving the same name overwrites in place - the name is the memory's
        identity, which is what makes the distillation update-vs-new check in Sub-project C possible.

        The path comes from Resolve-GenAIMemoryFilePath and NOWHERE else. Every guard that decides
        whether a write is allowed (New-GenAIMemory's guard 2, Get-GenAIMemoryOccupant feeding
        Resolve-GenAIDistillTarget) resolves through that same function, so the file a guard
        inspected is provably the file this writes.
    .PARAMETER Memory
        @{ Name; Description; Type; Triggers; Source; Created; Updated; Body }.
    .PARAMETER Scope
        'global' or 'workspace'.
    .PARAMETER WorkingDir
        The workspace's working directory (workspace scope only).
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .PARAMETER HistoryNote
        Commit subject for Save-GenAIMemoryHistoryPoint. When omitted (and -NoHistory is not set), a
        generic "update: <name> (<scope>, <source>)" subject is used instead of silence, so a new
        writer can never produce an unlogged change.
    .PARAMETER NoHistory
        Skip the post-write commit entirely. For a caller that will write ONE history point itself
        covering several file operations (e.g. a promote/demote scope move) - an empty -HistoryNote
        would fall through to the generic subject and produce a second commit, which is why this is
        a switch and not an empty string.
    .EXAMPLE
        Save-GenAIMemory -Memory $m -Scope global
    .NOTES
        PowerShell 7.6+. Private (not exported). Touches only the memory store.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user memory record; not destructive system state.')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Memory,
        [Parameter(Mandatory = $true)][ValidateSet('global', 'workspace')][string]$Scope,
        [string]$WorkingDir,
        [string]$Root,
        [string]$HistoryNote,
        [switch]$NoHistory
    )

    # Legacy-aware on the WRITE side on purpose (inside Resolve-GenAIMemoryFilePath): the name IS the
    # memory's identity and saving the same name must overwrite in place. Writing the new spelling
    # while a pre-Unicode ASCII-named file exists would leave TWO files carrying the same 'name:' -
    # both listed, both in the index. Resolved BEFORE the directory is created so that this is the
    # very same call a guard makes; creating the dir first would not change the answer (both probes
    # miss either way), but sharing one call is what makes guard and write provably agree.
    $path = Resolve-GenAIMemoryFilePath -Name ([string]$Memory.Name) -Scope $Scope -WorkingDir $WorkingDir -Root $Root
    $dir = Split-Path -Path $path -Parent
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    (ConvertTo-GenAIMemoryFile -Memory $Memory) | Set-Content -LiteralPath $path -Encoding UTF8

    # Commit AFTER the file exists, so a failed commit leaves a good file rather than the reverse.
    # A caller that supplies no note still gets a history point: an unlogged change is worse than a
    # vaguely-labelled one, and it is what stops a future writer slipping through silently.
    # -NoHistory is for a caller that will write ONE history point covering several file operations
    # (the scope move) - an empty -HistoryNote would fall through to the generic subject and produce
    # a second commit, which is why this is a switch and not an empty string.
    if (-not $NoHistory) {
        $note = if ([string]::IsNullOrWhiteSpace($HistoryNote)) { "update: $([string]$Memory.Name) ($Scope, $([string]$Memory.Source))" } else { $HistoryNote }
        Save-GenAIMemoryHistoryPoint -Message $note -Root $Root | Out-Null
    }

    return $path
}

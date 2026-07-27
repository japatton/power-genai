function Resolve-GenAIMemoryFilePath {
    <#
    .SYNOPSIS
        Resolves the single file path a memory of this name, in this scope, is stored at.
    .DESCRIPTION
        THE one place a memory's (name, scope) pair becomes a file path. Save-GenAIMemory writes
        here, Get-GenAIMemoryOccupant reads here, and because both call this function the file a
        guard inspects is provably the file the write lands on.

        That "provably" is the reason this exists as a function rather than two lines inlined twice.
        The path is NOT a pure function of the name: Resolve-GenAISafeNamePath falls back to the
        pre-Unicode ASCII spelling when only THAT file exists on disk (a fact stored as
        'caf-notes.md' before the Unicode change is still what a name spelled with an accent
        resolves to). The fallback is therefore filesystem-dependent, and no pure in-memory name
        comparison can see it. Three separate defects came from a guard comparing names in one
        namespace while the write resolved a path in another - the distillation collision guard, its
        stored-vs-derived variant, and /remember's guard 2 - each one able to destroy a
        human-authored fact with no prompt and no recovery (the memory dir has no git yet). Collapsing
        both sides onto one call is the fix that does not need a fourth special case.
    .PARAMETER Name
        The memory's name (its identity). Sanitized here; callers pass the display name as-is.
    .PARAMETER Scope
        'global' or 'workspace' - scopes are separate directories, so a name only collides within one.
    .PARAMETER WorkingDir
        The workspace's working directory (workspace scope only).
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        $p = Resolve-GenAIMemoryFilePath -Name 'coffee-preference' -Scope workspace -WorkingDir $wd
    .NOTES
        PowerShell 7.6+. Private (not exported). Resolution only: probes with Test-Path (via
        Resolve-GenAISafeNamePath's legacy fallback) and creates nothing.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Name,
        [Parameter(Mandatory = $true)][ValidateSet('global', 'workspace')][string]$Scope,
        [string]$WorkingDir,
        [string]$Root
    )

    $dir = Get-GenAIMemoryPath -Scope $Scope -WorkingDir $WorkingDir -Root $Root
    return (Resolve-GenAISafeNamePath -Root $dir -Name $Name -Suffix '.md')
}

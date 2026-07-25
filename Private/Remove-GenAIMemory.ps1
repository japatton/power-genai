function Remove-GenAIMemory {
    <#
    .SYNOPSIS
        Deletes a memory by name from the global or workspace scope; $true if one was deleted.
    .DESCRIPTION
        Resolves <safe-name>.md in both scopes and deletes whichever exists (workspace first, then
        global). Returns $false when nothing matched so callers can report "no such memory" instead
        of silently succeeding.
    .PARAMETER Name
        The memory's name (its identity, and the basis of its file name).
    .PARAMETER WorkingDir
        The workspace scope to search alongside global.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Remove-GenAIMemory -Name 'pester-5-pinned'
    .NOTES
        PowerShell 7.6+. Private (not exported). Deletes one file in the memory store.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Deletes one per-user memory record at explicit user request; the command layer confirms.')]
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$WorkingDir,
        [string]$Root
    )

    $safe = ConvertTo-GenAISessionSafeName -Name $Name
    $candidates = @(
        (Join-Path (Get-GenAIMemoryPath -Scope workspace -WorkingDir $WorkingDir -Root $Root) "$safe.md")
        (Join-Path (Get-GenAIMemoryPath -Scope global -Root $Root) "$safe.md")
    )
    foreach ($p in $candidates) {
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            Remove-Item -LiteralPath $p -Force
            return $true
        }
    }
    return $false
}

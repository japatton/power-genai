function Import-GenAIMemoryStore {
    <#
    .SYNOPSIS
        Loads the memory store into $script:GenAIMemory and caches its rendered index.
    .DESCRIPTION
        Index injection happens on EVERY turn, so the store is parsed once here and cached rather
        than re-read per turn (the same pattern as Import-GenAISkill -> $script:GenAISkills; the
        perf audit flags per-turn rework). Sets $script:GenAIMemory (always an array) and
        $script:GenAIMemoryIndex (the string Get-GenAISystemPrompt injects). Re-runnable: called at
        module load, by /reload (to pick up hand edits), on every session activation/switch (to
        re-key the index to the new working dir), and by every write path as its invalidation step.
    .PARAMETER WorkingDir
        The workspace scope to load alongside global; defaults to the active session's working dir.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .PARAMETER PassThru
        Also emit the loaded records.
    .EXAMPLE
        Import-GenAIMemoryStore          # after a write, to invalidate the cache
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the memory store; mutates module state.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Populates in-memory module state; no system state changes.')]
    [CmdletBinding()]
    param(
        [string]$WorkingDir,
        [string]$Root,
        [switch]$PassThru
    )

    if ([string]::IsNullOrWhiteSpace($WorkingDir)) { $WorkingDir = [string]$script:genAISessionWorkingDir }
    $records = @(Get-GenAIMemoryList -WorkingDir $WorkingDir -Root $Root)
    $script:GenAIMemory = $records
    $script:GenAIMemoryIndex = Format-GenAIMemoryIndex -Memories $records
    if ($PassThru) { return $records }
}

function Save-GenAIMemory {
    <#
    .SYNOPSIS
        Writes one memory record to the store and returns its file path.
    .DESCRIPTION
        Resolves the scope dir via Get-GenAIMemoryPath, creates it if needed, and writes
        <safe-name>.md (ConvertTo-GenAISessionSafeName over the record's Name). Saving the same
        name overwrites in place - the name is the memory's identity, which is what makes the
        distillation update-vs-new check in Sub-project C possible.
    .PARAMETER Memory
        @{ Name; Description; Type; Triggers; Source; Created; Updated; Body }.
    .PARAMETER Scope
        'global' or 'workspace'.
    .PARAMETER WorkingDir
        The workspace's working directory (workspace scope only).
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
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
        [string]$Root
    )

    $dir = Get-GenAIMemoryPath -Scope $Scope -WorkingDir $WorkingDir -Root $Root
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    $safe = ConvertTo-GenAISessionSafeName -Name ([string]$Memory.Name)
    $path = Join-Path $dir "$safe.md"
    (ConvertTo-GenAIMemoryFile -Memory $Memory) | Set-Content -LiteralPath $path -Encoding UTF8
    return $path
}

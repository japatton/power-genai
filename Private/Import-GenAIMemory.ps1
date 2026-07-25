function Import-GenAIMemory {
    <#
    .SYNOPSIS
        Reads and parses one memory file; returns $null when it is missing or malformed.
    .DESCRIPTION
        Thin IO wrapper over ConvertFrom-GenAIMemoryFile. Adds a 'Path' key so callers can show,
        remove, or promote the file. A malformed file is skipped ($null) rather than thrown, so one
        bad hand-edit cannot break store enumeration or the per-turn index.
    .PARAMETER Path
        Full path to a memory .md file.
    .EXAMPLE
        $m = Import-GenAIMemory -Path $p
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads one file.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try { $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 } catch { return $null }

    $m = ConvertFrom-GenAIMemoryFile -Content $raw
    if (-not $m.IsValid) { return $null }
    $m['Path'] = $Path
    return $m
}

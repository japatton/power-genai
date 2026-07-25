function ConvertTo-GenAISessionSafeName {
    <#
    .SYNOPSIS
        Sanitizes a session display name into a folder-safe name.
    .DESCRIPTION
        Pure. Replaces any character that is not a letter, digit, dash, or underscore with a dash,
        collapses runs of dashes, trims leading/trailing dashes; an empty result becomes 'session'.

        "Letter" and "digit" are UNICODE categories (\p{L}\p{N}), so a Cyrillic, CJK, or accented
        Latin name keeps its own spelling instead of being dashed into mush. Every ALL-ASCII name
        sanitizes byte-identically to the pre-Unicode rule (\p{L}\p{N} is a strict superset of
        [A-Za-z0-9]), which is what keeps existing session/task/checkpoint/memory directories
        resolving to the same paths - see tests/Private.SessionPath.Tests.ps1 for the proof table.
    .PARAMETER Name
        The display name to sanitize.
    .PARAMETER Legacy
        Apply the historical ASCII-only rule ([^A-Za-z0-9_-] -> dash) instead. Only for locating a
        directory created before the Unicode change; Resolve-GenAISafeNamePath is the caller.
    .EXAMPLE
        ConvertTo-GenAISessionSafeName -Name 'a/b:c'   # -> 'a-b-c'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Name = '', [switch]$Legacy)
    $s = ([string]$Name).Trim()
    $s = if ($Legacy) { $s -replace '[^A-Za-z0-9_-]', '-' } else { $s -replace '[^\p{L}\p{N}_-]', '-' }
    $s = ($s -replace '-{2,}', '-').Trim('-')
    if ([string]::IsNullOrEmpty($s)) { return 'session' }
    return $s
}

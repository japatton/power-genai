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

        The input is normalized to Unicode Normalization Form C (precomposed) before sanitizing,
        for BOTH the default and -Legacy rules. \p{L} matches a base letter but not a combining mark
        (\p{Mn}), so a canonically-DECOMPOSED accented letter (e.g. 'e' + COMBINING ACUTE ACCENT,
        U+0301) would keep the base letter and dash out the accent, while the precomposed spelling
        (U+00E9) survives whole - the same text, two different safe names. macOS in particular hands
        back NFD-decomposed paths from the filesystem, and Get-GenAIMemoryPath derives a workspace's
        memory directory from the session's working-dir path, so this is not just a paste-buffer
        edge case. FormC-normalizing first makes both spellings sanitize identically. Normalizing
        pure ASCII text is a documented no-op, so this cannot change any all-ASCII result (including
        under -Legacy).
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
    $s = $s.Normalize([Text.NormalizationForm]::FormC)
    $s = if ($Legacy) { $s -replace '[^A-Za-z0-9_-]', '-' } else { $s -replace '[^\p{L}\p{N}_-]', '-' }
    $s = ($s -replace '-{2,}', '-').Trim('-')
    if ([string]::IsNullOrEmpty($s)) { return 'session' }
    return $s
}

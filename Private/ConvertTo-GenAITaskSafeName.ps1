function ConvertTo-GenAITaskSafeName {
    <#
    .SYNOPSIS
        Sanitizes a task name into a folder-safe name (empty -> 'task').
    .DESCRIPTION
        Pure. Non letter/digit/dash/underscore -> dash; collapse dash runs; trim dashes; empty ->
        'task'. "Letter" and "digit" are UNICODE categories (\p{L}\p{N}), so a non-Latin task name
        keeps its own spelling; every ALL-ASCII name still sanitizes byte-identically to the
        pre-Unicode ASCII rule, so existing task directories keep resolving.
    .PARAMETER Name
        The display name to sanitize.
    .PARAMETER Legacy
        Apply the historical ASCII-only rule ([^A-Za-z0-9_-] -> dash) instead. Only for locating a
        directory created before the Unicode change; Resolve-GenAISafeNamePath is the caller.
    .EXAMPLE
        ConvertTo-GenAITaskSafeName -Name 'a/b:c'   # -> 'a-b-c'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Name = '', [switch]$Legacy)
    $s = ([string]$Name).Trim()
    $s = if ($Legacy) { $s -replace '[^A-Za-z0-9_-]', '-' } else { $s -replace '[^\p{L}\p{N}_-]', '-' }
    $s = ($s -replace '-{2,}', '-').Trim('-')
    if ([string]::IsNullOrEmpty($s)) { return 'task' }
    return $s
}

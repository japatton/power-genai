function ConvertTo-GenAISessionSafeName {
    <#
    .SYNOPSIS
        Sanitizes a session display name into a folder-safe name.
    .DESCRIPTION
        Pure. Replaces any character that is not a letter, digit, dash, or underscore with a dash,
        collapses runs of dashes, trims leading/trailing dashes; an empty result becomes 'session'.
    .PARAMETER Name
        The display name to sanitize.
    .EXAMPLE
        ConvertTo-GenAISessionSafeName -Name 'a/b:c'   # -> 'a-b-c'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Name = '')
    $s = ([string]$Name).Trim()
    $s = ($s -replace '[^A-Za-z0-9_-]', '-')
    $s = ($s -replace '-{2,}', '-').Trim('-')
    if ([string]::IsNullOrEmpty($s)) { return 'session' }
    return $s
}

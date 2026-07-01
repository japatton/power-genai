function ConvertTo-GenAITaskSafeName {
    <#
    .SYNOPSIS
        Sanitizes a task name into a folder-safe name (empty -> 'task').
    .DESCRIPTION
        Pure. Non [A-Za-z0-9_-] -> dash; collapse dash runs; trim dashes; empty -> 'task'.
    .PARAMETER Name
        The display name to sanitize.
    .EXAMPLE
        ConvertTo-GenAITaskSafeName -Name 'a/b:c'   # -> 'a-b-c'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Name = '')
    $s = ([string]$Name).Trim()
    $s = ($s -replace '[^A-Za-z0-9_-]', '-')
    $s = ($s -replace '-{2,}', '-').Trim('-')
    if ([string]::IsNullOrEmpty($s)) { return 'task' }
    return $s
}

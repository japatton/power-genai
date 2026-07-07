function Format-GenAIWriteAnnounce {
    <#
    .SYNOPSIS
        One Claude-Code-style per-file write announcement: '  <dot> Update(<path>) <mid> <N> lines'.
    .DESCRIPTION
        Pure presentation for files the gated apply pipelines have ALREADY written (the write itself
        is unchanged and stays human-gated). 'Write' for a new file, 'Update' for an existing one;
        the line-count tail is omitted when unknown (Lines <= 0).
    .PARAMETER Path
        Repo-relative path as written.
    .PARAMETER Existed
        Whether the file existed before the write.
    .PARAMETER Lines
        Line count of the new content (0 = unknown).
    .EXAMPLE
        Format-GenAIWriteAnnounce -Path 'Public/Thing.ps1' -Existed $true -Lines 42
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path, [bool]$Existed, [int]$Lines)
    $dot = [char]0x25CF
    $mid = [char]0x00B7
    $verb = if ($Existed) { 'Update' } else { 'Write' }
    $tail = if ($Lines -gt 0) { ' ' + $mid + ' ' + $Lines + ' lines' } else { '' }
    return ('  ' + $dot + ' ' + $verb + '(' + $Path + ')' + $tail)
}

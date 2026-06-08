function Get-GenAICommonPrefix {
    <#
    .SYNOPSIS
        Returns the longest common prefix of a set of strings (case-insensitive compare).
    .DESCRIPTION
        Used by Read-GenAILine's Tab-completion to fill the common prefix of multiple matching
        commands. Comparison is case-insensitive but the casing of the FIRST item is preserved
        in the result, matching the original inline behavior. Empty or single-item input is handled.
    .PARAMETER Items
        The candidate strings.
    .EXAMPLE
        Get-GenAICommonPrefix @('models','model','mode')   # -> 'mode'
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    param([string[]]$Items)
    if (-not $Items -or $Items.Count -eq 0) { return '' }
    $common = $Items[0]
    foreach ($h in $Items) {
        $max = [Math]::Min($common.Length, $h.Length)
        $i = 0
        while ($i -lt $max -and [char]::ToLower($common[$i]) -eq [char]::ToLower($h[$i])) { $i++ }
        $common = $common.Substring(0, $i)
    }
    return $common
}

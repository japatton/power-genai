function Get-GenAINextTaskStep {
    <#
    .SYNOPSIS
        Returns a task's next actionable step (first by Index whose Status is not done/skipped), or $null.
    .DESCRIPTION
        Pure. Sorts the task's Steps by Index and returns the first whose Status is neither 'done' nor
        'skipped' (so pending, failed, and a stale active are all actionable). $null when none remain or
        there are no steps. Does not mutate the task.
    .PARAMETER Task
        The task record hashtable (uses its .Steps array).
    .EXAMPLE
        Get-GenAINextTaskStep -Task $script:genAITaskActive
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $steps = @($Task.Steps)
    if ($steps.Count -eq 0) { return $null }
    foreach ($s in ($steps | Sort-Object { [int]$_.Index })) {
        if ([string]$s.Status -notin @('done', 'skipped')) { return $s }
    }
    return $null
}

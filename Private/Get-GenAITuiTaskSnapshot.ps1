function Get-GenAITuiTaskSnapshot {
    <#
    .SYNOPSIS
        Projects the active task ($script:genAITaskActive) into the task-sidebar render shape, or $null.
    .DESCRIPTION
        Returns a single object @{ Name; Status; Done; Total; Steps = @(@{ Num; Desc; Status }) } where
        Num is the 1-based step number (Index + 1), Done counts done/skipped steps, and Total is the step
        count; or $null when no task is active. The task analog of Get-GenAITuiSessionItems (which returns
        a list; a task is one object with steps, so this returns one snapshot, not an array).
    .EXAMPLE
        $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot
    .NOTES
        PowerShell 7.6+. Private (not exported). IO (reads the active-task state).
    #>
    [CmdletBinding()]
    param()

    $t = $script:genAITaskActive
    if (-not $t) { return $null }

    # The step /task run acts on next (first not done/skipped, by Index) renders as 'active' in the panel
    # while the task is running. The store never marks a *step* 'active', so derive it here (display-only).
    # Only a genuinely pending next step is highlighted; a failed next step keeps its 'failed' status.
    $activeIndex = $null
    if ([string]$t.Status -eq 'active') {
        foreach ($s in @($t.Steps)) {
            if ([string]$s.Status -notin @('done', 'skipped')) {
                if ($null -eq $activeIndex -or [int]$s.Index -lt [int]$activeIndex) { $activeIndex = [int]$s.Index }
            }
        }
        if ($null -ne $activeIndex) {
            $nextStep = @($t.Steps | Where-Object { [int]$_.Index -eq [int]$activeIndex })[0]
            if ($nextStep -and [string]$nextStep.Status -ne 'pending') { $activeIndex = $null }
        }
    }

    $steps = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($s in @($t.Steps)) {
        $st = if ($null -ne $activeIndex -and [int]$s.Index -eq [int]$activeIndex) { 'active' } else { [string]$s.Status }
        $steps.Add(@{ Num = [int]$s.Index + 1; Desc = [string]$s.Description; Status = $st })
    }
    $done = @($t.Steps | Where-Object { [string]$_.Status -in @('done', 'skipped') }).Count
    return @{
        Name   = [string]$t.Name
        Status = [string]$t.Status
        Done   = [int]$done
        Total  = @($t.Steps).Count
        Steps  = $steps.ToArray()
    }
}

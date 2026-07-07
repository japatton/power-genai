function Suspend-GenAIOtherActiveTask {
    <#
    .SYNOPSIS
        Demotes every task stored as active - except the named one - to paused (audited 'auto-paused').
    .DESCRIPTION
        Enforces the single-active invariant. Scans the task registry (Get-GenAITaskList) and, for each
        task whose Status is 'active' and whose Name differs from -ExceptName, snapshots it to 'paused'
        (Set-GenAITaskState), saves it, and appends an 'auto-paused' audit record. Pure-copy; no code
        execution. Called by Switch-GenAITaskTo (non-terminal path) and the /task resume subcommand.
        RETURNS the [string[]] names it auto-paused (empty when none) so callers can surface them; callers
        that ignore the output are unaffected.
    .PARAMETER ExceptName
        The task to leave alone (the one being activated).
    .PARAMETER Now
        ISO-8601 timestamp for LastUsed / audit time.
    .EXAMPLE
        Suspend-GenAIOtherActiveTask -ExceptName 'build-foo' -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Touches the tasks registry + audit log only.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Persists per-user task records + audit lines; no code execution.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ExceptName,
        [Parameter(Mandatory = $true)][string]$Now
    )
    $pausedNames = [System.Collections.Generic.List[string]]::new()
    foreach ($t in @(Get-GenAITaskList)) {
        if (([string]$t.Status -eq 'active') -and ([string]$t.Name -ne $ExceptName)) {
            $paused = Set-GenAITaskState -Task $t -Status 'paused' -Now $Now
            Save-GenAITask -Task $paused
            Add-GenAITaskAuditRecord -Name ([string]$paused.Name) -Record @{ time = $Now; event = 'auto-paused'; user = $env:USERNAME; reason = 'another task activated' }
            [void]$pausedNames.Add([string]$paused.Name)
        }
    }
    return $pausedNames.ToArray()
}

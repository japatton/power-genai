function Format-GenAITaskResumeNudge {
    <#
    .SYNOPSIS
        Builds the startup task-resume nudge line for an in-progress (non-terminal) task (pure).
    .DESCRIPTION
        Pure string builder. Returns "Task '<name>' (<done>/<total> done, <status>) - /task resume to
        continue." No IO, no state, and no activation - the TUI loop prints this once at startup as a
        hint; the user still runs /task resume (or /task switch) to reattach. Done/Total mirror the
        Get-GenAITuiTaskSnapshot counting rules (done + skipped over the total step count).
    .PARAMETER Name
        The task name.
    .PARAMETER Done
        Count of completed steps (done + skipped).
    .PARAMETER Total
        Total step count.
    .PARAMETER Status
        The task status (new/active/paused).
    .EXAMPLE
        Format-GenAITaskResumeNudge -Name 'add-foo' -Done 2 -Total 5 -Status 'paused'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [int]$Done,
        [int]$Total,
        [string]$Status
    )
    return ("Task '" + $Name + "' (" + $Done + "/" + $Total + " done, " + $Status + ") - /task resume to continue.")
}

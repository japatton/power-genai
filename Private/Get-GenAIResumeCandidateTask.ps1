function Get-GenAIResumeCandidateTask {
    <#
    .SYNOPSIS
        Returns the most-recently-used non-terminal task to resume, or $null when there is none.
    .DESCRIPTION
        Reads the task registry via Get-GenAITaskList (which sorts active-first then LastUsed desc),
        filters out terminal (done/abandoned) tasks via Test-GenAITaskTerminal, and returns the first
        survivor - the same "most-recently-used open task" both the startup resume nudge and the cold-start
        /task resume fallback point at. Returns $null when every task is terminal or the registry is empty.
        The only IO is the registry read; the selection itself is pure.
    .EXAMPLE
        $candidate = Get-GenAIResumeCandidateTask
    .NOTES
        PowerShell 7.6+. Private (not exported). No code execution.
    #>
    [CmdletBinding()]
    param()
    return @(Get-GenAITaskList | Where-Object { -not (Test-GenAITaskTerminal -Task $_) }) | Select-Object -First 1
}

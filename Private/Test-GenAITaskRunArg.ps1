function Test-GenAITaskRunArg {
    <#
    .SYNOPSIS
        True when a /task argument string begins a 'run' subcommand (run / run all / run <n>).
    .DESCRIPTION
        Used by the TUI loop to auto-switch the sidebar to task mode when a run starts. 'runner' and
        other words are not matched (word-boundary on 'run'). Pure.
    .PARAMETER Arg
        The argument string after '/task'.
    .EXAMPLE
        if (Test-GenAITaskRunArg -Arg $cmdArgs) { $state.SidebarMode = 'task' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Arg)
    return [bool]([string]$Arg -match '^\s*run(\s|$)')
}

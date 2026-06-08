function Get-GenAITaskTriage {
    <#
    .SYNOPSIS
        Collects scheduled tasks and builds an AI persistence-triage prompt (the /triage-tasks command).
    .DESCRIPTION
        Read-only collection via Get-ScheduledTask (task name/path, state, run-as account, run level, and
        the primary action), falling back to 'schtasks /query' if that module is unavailable. Builds a
        triage prompt with ConvertTo-GenAITriagePrompt and returns it; as a 'Prompt' command the REPL
        sends it to the AI and streams the analysis. An optional argument focuses the analysis.
    .PARAMETER CommandInput
        Optional free-text focus hint (e.g. 'tasks running as SYSTEM').
    .EXAMPLE
        /triage-tasks
    .NOTES
        Windows PowerShell 5.1. Registered as /triage-tasks (Type 'Prompt'). Read-only collection.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "Collecting scheduled tasks..." -ForegroundColor DarkGray
    $rows = @()
    try {
        $tasks = Get-ScheduledTask -ErrorAction Stop
        $rows = foreach ($t in $tasks) {
            $act = ''
            try {
                $a = @($t.Actions)[0]
                if ($a) { $act = (("{0} {1}" -f $a.Execute, $a.Arguments)).Trim() }
            } catch { $act = '' }
            [pscustomobject]@{
                Task     = $t.TaskName
                Path     = $t.TaskPath
                State    = $t.State
                RunAs    = $t.Principal.UserId
                RunLevel = $t.Principal.RunLevel
                Action   = $act
            }
        }
    } catch {
        Write-Verbose ("Get-ScheduledTask unavailable, falling back to schtasks: " + $_.Exception.Message)
        $rows = & schtasks /query /fo csv /v 2>$null | ConvertFrom-Csv | ForEach-Object {
            [pscustomobject]@{ Task = $_.TaskName; Path = ''; State = $_.Status; RunAs = $_.'Run As User'; RunLevel = ''; Action = $_.'Task To Run' }
        }
    }

    $instruction = 'You are a Windows persistence-hunting analyst. Review these scheduled tasks and flag likely persistence or abuse: tasks launching scripts or encoded commands, executables under TEMP / AppData / user-profile paths, tasks running as SYSTEM or at the highest run level, and anything that does not resemble legitimate vendor/OS tasks. For each flagged task give Task and Path, the concern, and a next step. A clean list is a valid finding.'
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) { $instruction += " Focus especially on: $CommandInput" }
    return ConvertTo-GenAITriagePrompt -Title 'Scheduled tasks' -Instruction $instruction -Rows @($rows)
}

Register-GenAISlashCommand -Name 'triage-tasks' -Description 'Collect scheduled tasks and have the AI flag persistence/abuse' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAITaskTriage -CommandInput $CommandInput
}

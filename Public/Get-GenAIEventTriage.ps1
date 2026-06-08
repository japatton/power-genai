function Get-GenAIEventTriage {
    <#
    .SYNOPSIS
        Collects recent security-relevant Windows events and builds an AI triage prompt (the /triage-events command).
    .DESCRIPTION
        Read-only collection via Get-WinEvent of the last day's failed logons (Security 4625), service
        installs (System 7045), and critical/error entries from System and Application (each capped).
        Logs that are inaccessible (e.g. Security without elevation) are skipped. Builds a triage prompt
        with ConvertTo-GenAITriagePrompt and returns it; as a 'Prompt' command the REPL streams the
        analysis. An optional argument focuses the analysis.
    .PARAMETER CommandInput
        Optional free-text focus hint (e.g. 'lateral movement').
    .EXAMPLE
        /triage-events
    .NOTES
        Windows PowerShell 5.1. Registered as /triage-events (Type 'Prompt'). Read-only collection.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "Collecting recent security-relevant events..." -ForegroundColor DarkGray
    $rows = @()
    $start = (Get-Date).AddDays(-1)
    $filters = @(
        @{ LogName = 'Security'; Id = 4625 },
        @{ LogName = 'System'; Id = 7045 },
        @{ LogName = 'System'; Level = 1, 2 },
        @{ LogName = 'Application'; Level = 1, 2 }
    )
    foreach ($f in $filters) {
        try {
            $f2 = $f.Clone()
            $f2.StartTime = $start
            $evts = Get-WinEvent -FilterHashtable $f2 -MaxEvents 30 -ErrorAction Stop
            foreach ($e in $evts) {
                $msg = [string]$e.Message
                if ($msg.Length -gt 200) { $msg = $msg.Substring(0, 200) }
                $rows += [pscustomobject]@{
                    Time     = $e.TimeCreated
                    Log      = $e.LogName
                    Id       = $e.Id
                    Level    = $e.LevelDisplayName
                    Provider = $e.ProviderName
                    Message  = ($msg -replace '\s+', ' ')
                }
            }
        } catch {
            Write-Verbose ("Event query skipped for " + $f.LogName + ": " + $_.Exception.Message)
        }
    }

    $instruction = 'You are a Windows incident-response analyst. Review these recent events (failed logons, service installs, and system/application errors) and summarize likely indicators of compromise or operational problems, grouping related events. For each notable finding give the event Id, why it matters, and a next step.'
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) { $instruction += " Focus especially on: $CommandInput" }
    return ConvertTo-GenAITriagePrompt -Title 'Recent events' -Instruction $instruction -Rows @($rows)
}

Register-GenAISlashCommand -Name 'triage-events' -Description 'Collect recent security-relevant event-log entries and have the AI summarize IOCs' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAIEventTriage -CommandInput $CommandInput
}

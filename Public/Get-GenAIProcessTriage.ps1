function Get-GenAIProcessTriage {
    <#
    .SYNOPSIS
        Collects running processes (paths + signatures) and builds an AI anomaly-triage prompt (the /triage-processes command).
    .DESCRIPTION
        Read-only collection via Win32_Process (name, PID, executable path, parent, command line) plus
        the Authenticode signature status of each executable. Builds a triage prompt with
        ConvertTo-GenAITriagePrompt (secrets in command lines are redacted; the list is capped) and
        returns it; as a 'Prompt' command the REPL sends it to the AI and streams the analysis.
    .PARAMETER CommandInput
        Unused (accepts the slash-command argument for signature compatibility).
    .EXAMPLE
        /triage-processes
    .NOTES
        Windows PowerShell 5.1. Registered as /triage-processes (Type 'Prompt'). Sends host process
        telemetry to the internal gateway; collection is read-only.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "Collecting processes (with signatures)..." -ForegroundColor DarkGray
    $procs = Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue

    $rows = foreach ($p in $procs) {
        $sig = 'n/a'
        if ($p.ExecutablePath -and (Test-Path -LiteralPath $p.ExecutablePath -ErrorAction SilentlyContinue)) {
            try { $sig = (Get-AuthenticodeSignature -LiteralPath $p.ExecutablePath -ErrorAction Stop).Status } catch { $sig = 'unknown' }
        }
        [pscustomobject]@{
            ProcessId   = $p.ProcessId
            Name        = $p.Name
            Path        = $p.ExecutablePath
            Parent      = $p.ParentProcessId
            Signature   = $sig
            CommandLine = $p.CommandLine
        }
    }

    $instruction = 'You are a Windows incident-response analyst. Review this process list and flag anything suspicious: unsigned or invalid-signature executables (especially under C:\Windows or System32), processes running from TEMP / user-profile / AppData paths, names that masquerade as system binaries, unusual parent-child relationships, and known living-off-the-land binaries. For each flagged item give the ProcessId, why it is suspicious, and a suggested next step. A clean list is also a valid finding - say so plainly.'
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) { $instruction += " Focus especially on: $CommandInput" }
    return ConvertTo-GenAITriagePrompt -Title 'Running processes' -Instruction $instruction -Rows @($rows | Sort-Object Name)
}

Register-GenAISlashCommand -Name 'triage-processes' -Description 'Collect running processes (paths/signatures) and have the AI flag anomalies' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAIProcessTriage -CommandInput $CommandInput
}

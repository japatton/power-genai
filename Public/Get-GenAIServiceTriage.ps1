function Get-GenAIServiceTriage {
    <#
    .SYNOPSIS
        Collects Windows services and builds an AI anomaly-triage prompt (the /triage-services command).
    .DESCRIPTION
        Read-only collection via Win32_Service (name, display name, state, start mode, run-as account,
        binary path). Builds a triage prompt with ConvertTo-GenAITriagePrompt and returns it; as a
        'Prompt' command the REPL sends it to the AI and streams the analysis.
    .PARAMETER CommandInput
        Unused (accepts the slash-command argument for signature compatibility).
    .EXAMPLE
        /triage-services
    .NOTES
        Windows PowerShell 5.1. Registered as /triage-services (Type 'Prompt'). Read-only collection.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "Collecting services..." -ForegroundColor DarkGray
    $svcs = Get-CimInstance -ClassName Win32_Service -ErrorAction SilentlyContinue

    $rows = foreach ($s in $svcs) {
        [pscustomobject]@{
            Name      = $s.Name
            Display   = $s.DisplayName
            State     = $s.State
            StartMode = $s.StartMode
            Account   = $s.StartName
            Path      = $s.PathName
        }
    }

    $instruction = 'You are a Windows security analyst. Review these services and flag risks: unquoted service paths that contain spaces, binaries located in TEMP / user-profile / AppData / non-standard directories, services running under unusual accounts, and auto-start services pointing at scripts or odd executables. For each flagged service give its Name, the issue, and a suggested next step. A clean list is a valid finding.'
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) { $instruction += " Focus especially on: $CommandInput" }
    return ConvertTo-GenAITriagePrompt -Title 'Windows services' -Instruction $instruction -Rows @($rows | Sort-Object Name)
}

Register-GenAISlashCommand -Name 'triage-services' -Description 'Collect Windows services and have the AI flag misconfigurations/risks' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAIServiceTriage -CommandInput $CommandInput
}

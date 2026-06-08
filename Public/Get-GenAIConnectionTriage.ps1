function Get-GenAIConnectionTriage {
    <#
    .SYNOPSIS
        Collects active TCP connections (with owning process) and builds an AI triage prompt (the /triage-connections command).
    .DESCRIPTION
        Read-only collection via Get-NetTCPConnection (mapped to the owning process), falling back to
        'netstat -ano' if that cmdlet is unavailable. Builds a triage prompt with
        ConvertTo-GenAITriagePrompt and returns it; as a 'Prompt' command the REPL sends it to the AI
        and streams the analysis.
    .PARAMETER CommandInput
        Unused (accepts the slash-command argument for signature compatibility).
    .EXAMPLE
        /triage-connections
    .NOTES
        Windows PowerShell 5.1. Registered as /triage-connections (Type 'Prompt'). Read-only collection.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "Collecting TCP connections..." -ForegroundColor DarkGray
    $rows = @()
    try {
        $conns = Get-NetTCPConnection -ErrorAction Stop
        $rows = foreach ($c in $conns) {
            $pname = '?'
            try { $pname = (Get-Process -Id $c.OwningProcess -ErrorAction Stop).ProcessName } catch { $pname = '?' }
            [pscustomobject]@{
                Local   = ("{0}:{1}" -f $c.LocalAddress, $c.LocalPort)
                Remote  = ("{0}:{1}" -f $c.RemoteAddress, $c.RemotePort)
                State   = $c.State
                PID     = $c.OwningProcess
                Process = $pname
            }
        }
    } catch {
        # Fallback for hosts without the NetTCPIP module: parse netstat.
        $rows = & netstat -ano | Select-Object -Skip 4 | ForEach-Object {
            $f = @(($_ -split '\s+') | Where-Object { $_ })
            if ($f.Count -ge 4 -and $f[0] -match '^(TCP|UDP)$') {
                [pscustomobject]@{
                    Local   = $f[1]
                    Remote  = $f[2]
                    State   = if ($f.Count -ge 5) { $f[3] } else { '' }
                    PID     = $f[-1]
                    Process = ''
                }
            }
        }
    }

    $instruction = 'You are a network security analyst. Review these TCP connections and flag concerns: listeners on unusual ports, established outbound connections to unexpected or public remote addresses, processes whose listening/connecting behavior does not match their normal role, and possible beaconing. For each flagged item give the local/remote endpoint and owning process, why it is notable, and a next step. A clean list is a valid finding.'
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) { $instruction += " Focus especially on: $CommandInput" }
    return ConvertTo-GenAITriagePrompt -Title 'TCP connections' -Instruction $instruction -Rows @($rows)
}

Register-GenAISlashCommand -Name 'triage-connections' -Description 'Collect active TCP connections (with owning process) and have the AI flag concerns' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAIConnectionTriage -CommandInput $CommandInput
}

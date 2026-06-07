function global:Invoke-LatencyTest {
    <#
    .SYNOPSIS
        Pings one or more hosts and reports average latency and packet loss (the /ping command).
    .DESCRIPTION
        Sends ICMP echoes with System.Net.NetworkInformation.Ping and prints a one-line status per
        host (online/offline, sent/received, loss %, average ms). Accepts pipeline input.
    .PARAMETER ComputerName
        One or more hostnames or IP addresses to ping.
    .PARAMETER Count
        Number of echoes per host (1-100, default 4).
    .PARAMETER TimeoutMs
        Per-echo timeout in milliseconds (default 2000).
    .EXAMPLE
        Invoke-LatencyTest -ComputerName api.genai.mil -Count 6
    .EXAMPLE
        '8.8.8.8','1.1.1.1' | Invoke-LatencyTest
    .NOTES
        Windows PowerShell 5.1. Registered as the /ping slash command.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, HelpMessage = "The hostname or IP address to ping.")]
        [ValidateNotNullOrEmpty()]
        [string[]]$ComputerName,

        [Parameter(Mandatory = $false)]
        [ValidateRange(1, 100)]
        [int]$Count = 4,

        [Parameter(Mandatory = $false)]
        [int]$TimeoutMs = 2000
    )

    begin {
        $ping = [System.Net.NetworkInformation.Ping]::new()
    }

    process {
        foreach ($hostName in $ComputerName) {
            try {
                $sumLatency = 0
                $successfulPings = 0

                for ($i = 1; $i -le $Count; $i++) {
                    $reply = $ping.Send($hostName, $TimeoutMs)
                    if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                        $sumLatency += $reply.RoundtripTime
                        $successfulPings++
                    }
                    if ($i -lt $Count) { Start-Sleep -Milliseconds 250 }
                }

                if ($successfulPings -gt 0) {
                    $averageLatency = $sumLatency / $successfulPings
                    $loss = "{0:P0}" -f (($Count - $successfulPings) / $Count)
                    $avgMs = [math]::Round($averageLatency, 2)
                    Write-Host "Host: $hostName | Status: Online | Sent: $Count | Recv: $successfulPings | Loss: $loss | Avg Latency: ${avgMs}ms" -ForegroundColor Green
                } else {
                    Write-Host "Host: $hostName | Status: Offline | Sent: $Count | Recv: 0 | Loss: 100% | Avg Latency: N/A" -ForegroundColor Red
                }
            } catch {
                Write-Host "Failed to resolve or ping $hostName`: $_" -ForegroundColor Yellow
            }
        }
    }

    end {
        if ($null -ne $ping) {
            $ping.Dispose()
        }
    }
}

Register-GenAISlashCommand -Name 'ping' -Description 'Pings a host and shows latency' -Type 'Action' -Action {
    param($CommandInput)
    global:Invoke-LatencyTest -ComputerName $CommandInput
}

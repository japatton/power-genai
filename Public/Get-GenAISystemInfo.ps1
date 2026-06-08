function Get-GenAISystemInfo {
    <#
    .SYNOPSIS
        Collects OS + patch info and builds an AI health/patch-posture prompt (the /sysinfo command).
    .DESCRIPTION
        Read-only collection of Win32_OperatingSystem (version, build, install date, last boot/uptime,
        free memory) and recent hotfixes (Get-HotFix). Builds a prompt with ConvertTo-GenAITriagePrompt
        (OS summary in the instruction, hotfixes as the table) and returns it; as a 'Prompt' command the
        REPL streams the advice. An optional argument focuses the analysis.
    .PARAMETER CommandInput
        Optional free-text focus hint (e.g. 'patch compliance').
    .EXAMPLE
        /sysinfo
    .NOTES
        Windows PowerShell 5.1. Registered as /sysinfo (Type 'Prompt'). Read-only collection.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "Collecting system info..." -ForegroundColor DarkGray
    $summary = 'unavailable'
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($os) {
        $uptime = (Get-Date) - $os.LastBootUpTime
        $summary = ("OS {0} (version {1}, build {2}); installed {3:yyyy-MM-dd}; last boot {4:yyyy-MM-dd HH:mm}; uptime {5}d {6}h; free physical memory {7} MB" -f $os.Caption, $os.Version, $os.BuildNumber, $os.InstallDate, $os.LastBootUpTime, $uptime.Days, $uptime.Hours, [math]::Round($os.FreePhysicalMemory / 1024))
    }

    $hotfixes = @()
    try {
        $hotfixes = Get-HotFix -ErrorAction Stop | Sort-Object InstalledOn -Descending |
            Select-Object -First 15 HotFixID, Description, InstalledOn
    } catch {
        Write-Verbose ("Get-HotFix failed: " + $_.Exception.Message)
    }

    $instruction = "You are a Windows patch and health advisor. Given this system summary and the recently installed hotfixes, assess patch posture (gaps or a very old last-patch date), flag a likely pending reboot from long uptime, and note any health concerns - with concrete next steps. System summary: $summary"
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) { $instruction += " Focus especially on: $CommandInput" }
    return ConvertTo-GenAITriagePrompt -Title 'Recently installed hotfixes' -Instruction $instruction -Rows @($hotfixes)
}

Register-GenAISlashCommand -Name 'sysinfo' -Description 'Collect OS + patch info and have the AI advise on health/patch posture' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAISystemInfo -CommandInput $CommandInput
}

function Add-GenAITaskAuditRecord {
    <#
    .SYNOPSIS
        Append one JSON line to a task's audit log (<Root>\<safe>\task-audit.jsonl); never throws.
    .PARAMETER Name
        Task name (sanitized to find the folder).
    .PARAMETER Record
        The audit record (hashtable).
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .NOTES
        PowerShell 7.6+. Private (not exported). Audit must never abort a task command.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][hashtable]$Record,
        [string]$Root
    )
    try {
        $ErrorActionPreference = 'Stop'
        if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
        # Must land in the SAME directory as the task record, including a legacy ASCII-spelled one.
        $dir = Resolve-GenAISafeNamePath -Root $Root -Name $Name -Kind task
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path (Join-Path $dir 'task-audit.jsonl') -Value ($Record | ConvertTo-Json -Depth 6 -Compress) -Encoding utf8
    } catch {
        # Audit must never abort a task command.
        Write-Verbose ('task audit write failed: ' + $_.Exception.Message)
    }
}

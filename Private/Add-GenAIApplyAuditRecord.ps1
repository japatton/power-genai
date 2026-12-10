function Add-GenAIApplyAuditRecord {
    <# .SYNOPSIS Append one JSON line to the apply audit log; never throws. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Record, [string]$Path)
    try {
        if ([string]::IsNullOrWhiteSpace($Path)) {
            $moduleBase = Split-Path -Path $PSScriptRoot -Parent
            $Path = Join-Path $moduleBase 'Logs\apply-audit.jsonl'
        }
        $dir = Split-Path -Path $Path -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path $Path -Value ($Record | ConvertTo-Json -Depth 6 -Compress) -Encoding utf8
    } catch {
        # Audit must never abort an apply.
        Write-Verbose ('apply audit write failed: ' + $_.Exception.Message)
    }
}

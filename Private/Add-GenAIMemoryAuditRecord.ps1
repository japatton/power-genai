function Add-GenAIMemoryAuditRecord {
    <#
    .SYNOPSIS
        Appends one JSON line to the memory distillation audit log.
    .DESCRIPTION
        Mirrors Add-GenAIApplyAuditRecord: append-only JSONL at <moduleBase>\Logs\memory-audit.jsonl
        (override with -Path for tests), one compact object per line.

        This function NEVER throws. A distillation audit exists to record what a model proposed and
        what the human decided; a broken or unwritable log must not abort a write the user already
        confirmed, nor corrupt the memory store. Failures are swallowed deliberately.
    .PARAMETER Record
        The audit record. Callers supply timestampUtc, user, model, trigger, name, type, scope,
        disposition, decision, and description.
    .PARAMETER Path
        Override for the log path (tests pass a TestDrive path).
    .EXAMPLE
        Add-GenAIMemoryAuditRecord -Record @{ decision = 'declined'; name = 'x' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Appends to the audit log; never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Appends an audit line; failures are swallowed by design.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Record,
        [string]$Path
    )
    try {
        if ([string]::IsNullOrWhiteSpace($Path)) {
            $moduleBase = Split-Path -Path $PSScriptRoot -Parent
            $Path = Join-Path $moduleBase 'Logs\memory-audit.jsonl'
        }
        $dir = Split-Path -Path $Path -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path $Path -Value ($Record | ConvertTo-Json -Depth 6 -Compress) -Encoding utf8
    } catch {
        # Audit must never abort a distillation the user already confirmed.
        Write-Verbose ('memory audit write failed: ' + $_.Exception.Message)
    }
}

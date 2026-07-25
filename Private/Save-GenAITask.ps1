function Save-GenAITask {
    <#
    .SYNOPSIS
        Writes one task record to the registry (<Root>\<safe-name>\task.json).
    .DESCRIPTION
        Creates the per-task directory under -Root (default Get-GenAITaskPath) and serializes the
        record as JSON (depth 12). The folder name is the sanitized task Name.
    .PARAMETER Task
        The record to write.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .EXAMPLE
        Save-GenAITask -Task $rec
    .NOTES
        PowerShell 7.6+. Private (not exported). Touches the tasks registry only.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user task record; not destructive system state.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Task,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
    # Legacy-aware on the WRITE side on purpose: writing the new spelling while this task already
    # lives under the pre-Unicode ASCII spelling would fork it into two directories (and two audit
    # logs) that both enumerate under the same display name.
    $dir = Resolve-GenAISafeNamePath -Root $Root -Name ([string]$Task.Name) -Kind task
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Task | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $dir 'task.json') -Encoding UTF8
}

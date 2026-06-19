function Save-GenAISession {
    <#
    .SYNOPSIS
        Writes one session record to the registry (<Root>\<safe-name>\session.json).
    .DESCRIPTION
        Creates the per-session directory under -Root (default Get-GenAISessionPath) and serializes
        the record as JSON. The folder name is the sanitized session Name.
    .PARAMETER Session
        The record to write.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAISessionPath.
    .EXAMPLE
        Save-GenAISession -Session $rec
    .NOTES
        PowerShell 7.6+. Private (not exported). Touches the sessions registry only.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user session record; not destructive system state.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Session,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    $safe = ConvertTo-GenAISessionSafeName -Name ([string]$Session.Name)
    $dir = Join-Path $Root $safe
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Session | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $dir 'session.json') -Encoding UTF8
}

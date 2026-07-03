function Test-GenAIVerifyGate {
    <#
    .SYNOPSIS
        Evaluates whether the human-fixed VerifyCommand may run (the env + per-task gates), or why not.
    .DESCRIPTION
        Pure over its inputs (reads $env:POWERGENAI_ENABLE_VERIFY only). Returns
        @{ Allowed; Reason } where Reason is 'env' (box flag off), 'task' (task not verify-enabled),
        'nocmd' (no verify command), or 'ok'. The per-session typed confirmation is enforced by the caller,
        not here. Never runs anything.
    .PARAMETER Task
        The task record hashtable (uses VerifyEnabled + VerifyCommand).
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $flag = [string]$env:POWERGENAI_ENABLE_VERIFY
    $envOn = (-not [string]::IsNullOrWhiteSpace($flag)) -and ($flag -notin @('0', 'false', 'False', 'no', 'off', 'Off', 'No', 'FALSE'))
    if (-not $envOn) { return @{ Allowed = $false; Reason = 'env' } }
    if (-not [bool]$Task.VerifyEnabled) { return @{ Allowed = $false; Reason = 'task' } }
    if ([string]::IsNullOrWhiteSpace([string]$Task.VerifyCommand)) { return @{ Allowed = $false; Reason = 'nocmd' } }
    return @{ Allowed = $true; Reason = 'ok' }
}

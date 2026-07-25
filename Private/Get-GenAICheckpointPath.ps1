function Get-GenAICheckpointPath {
    <# .SYNOPSIS The per-session checkpoint dir (<Root>\<safe>\checkpoints); does not create it. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SessionName, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    # Checkpoints hang off the session's own directory, so resolve it the way the session store does
    # (Resolve-GenAISafeNamePath) - a legacy ASCII-spelled session keeps its existing checkpoints.
    return (Join-Path (Resolve-GenAISafeNamePath -Root $Root -Name $SessionName) 'checkpoints')
}

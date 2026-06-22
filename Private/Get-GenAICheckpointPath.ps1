function Get-GenAICheckpointPath {
    <# .SYNOPSIS The per-session checkpoint dir (<Root>\<safe>\checkpoints); does not create it. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SessionName, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    $safe = ConvertTo-GenAISessionSafeName -Name $SessionName
    return (Join-Path (Join-Path $Root $safe) 'checkpoints')
}

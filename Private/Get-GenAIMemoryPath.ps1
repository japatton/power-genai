function Get-GenAIMemoryPath {
    <#
    .SYNOPSIS
        Resolves a memory store directory (root, global scope, or a workspace scope).
    .DESCRIPTION
        Returns <AppDataRoot>\Memory for -Scope root (the default), <...>\Memory\global for
        -Scope global, and <...>\Memory\workspaces\<safe-name> for -Scope workspace (the safe name
        derives from -WorkingDir via ConvertTo-GenAISessionSafeName). The 'workspaces' interlevel
        keeps a workspace from ever colliding with the global dir. Creates nothing on disk.
    .PARAMETER Scope
        'root' (default), 'global', or 'workspace'.
    .PARAMETER WorkingDir
        The workspace's working directory; defaults to the current location. Workspace scope only.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\dev\power-genai'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure resolution: no I/O.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [ValidateSet('root', 'global', 'workspace')][string]$Scope = 'root',
        [string]$WorkingDir,
        [string]$Root
    )

    $base = if (-not [string]::IsNullOrWhiteSpace($Root)) { $Root }
            else { Join-Path (Get-GenAIAppDataRoot) 'Memory' }

    switch ($Scope) {
        'global' { return (Join-Path $base 'global') }
        'workspace' {
            $wd = if (-not [string]::IsNullOrWhiteSpace($WorkingDir)) { $WorkingDir } else { (Get-Location).Path }
            $safe = ConvertTo-GenAISessionSafeName -Name $wd
            return (Join-Path (Join-Path $base 'workspaces') $safe)
        }
        default { return $base }
    }
}

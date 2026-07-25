function Get-GenAIMemoryPath {
    <#
    .SYNOPSIS
        Resolves a memory store directory (root, global scope, or a workspace scope).
    .DESCRIPTION
        Returns <AppDataRoot>\Memory for -Scope root (the default), <...>\Memory\global for
        -Scope global, and <...>\Memory\workspaces\<safe-name> for -Scope workspace (the safe name
        derives from -WorkingDir via Resolve-GenAISafeNamePath). The 'workspaces' interlevel
        keeps a workspace from ever colliding with the global dir. Creates nothing on disk.

        Not quite pure: with -Scope workspace and -WorkingDir omitted it reads (Get-Location).Path,
        so the answer depends on hidden process state. That is the fallback the module-load call
        rides on (no session working dir exists yet at import), so callers that care which workspace
        they are addressing MUST pass -WorkingDir explicitly rather than trust the cwd.
    .PARAMETER Scope
        'root' (default), 'global', or 'workspace'.
    .PARAMETER WorkingDir
        The workspace's working directory; defaults to the current location. Workspace scope only.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\dev\power-genai'
    .NOTES
        PowerShell 7.6+. Private (not exported). Resolution only - writes and creates nothing - but
        the -WorkingDir-omitted workspace branch READS the current location, so it is not pure; the
        workspace branch also probes with Test-Path (via Resolve-GenAISafeNamePath's legacy-name
        fallback), which likewise never creates anything.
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
            # Legacy-aware: a working dir with a non-ASCII path segment used to sanitize differently,
            # so resolve through Resolve-GenAISafeNamePath or every memory in that workspace would
            # vanish from the listing and the prompt index behind a new, empty directory.
            return (Resolve-GenAISafeNamePath -Root (Join-Path $base 'workspaces') -Name $wd)
        }
        default { return $base }
    }
}

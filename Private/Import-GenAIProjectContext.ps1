function Import-GenAIProjectContext {
    <#
    .SYNOPSIS
        Loads standing project instructions from POWERGENAI.md files (global, then cwd).
    .DESCRIPTION
        The Claude-Code-style per-directory context: %APPDATA%\PowerGenAI\POWERGENAI.md
        (global) and .\POWERGENAI.md (project) concatenate (global first, blank-line joined)
        into the standing system prompt via Get-GenAISystemPrompt. Capped at 16000 chars.
        Returns @{ Context; Loaded (paths array); Truncated }.
    .PARAMETER GlobalPath
        Override for tests; defaults to %APPDATA%\PowerGenAI\POWERGENAI.md.
    .PARAMETER LocalPath
        Override for tests; defaults to .\POWERGENAI.md (resolved against the cwd).
    .EXAMPLE
        $pc = Import-GenAIProjectContext
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$GlobalPath = (Join-Path $env:APPDATA 'PowerGenAI\POWERGENAI.md'),
        [string]$LocalPath = (Join-Path (Get-Location).Path 'POWERGENAI.md')
    )

    $parts = [System.Collections.Generic.List[string]]::new()
    $loaded = [System.Collections.Generic.List[string]]::new()
    foreach ($p in @($GlobalPath, $LocalPath)) {
        if ($p -and (Test-Path $p)) {
            $text = (Get-Content -Path $p -Raw).Trim()
            if ($text.Length -gt 0) {
                $parts.Add($text)
                $loaded.Add($p)
            }
        }
    }
    if ($parts.Count -eq 0) { return @{ Context = $null; Loaded = @(); Truncated = $false } }

    $ctx = $parts -join "`n`n"
    $truncated = $false
    if ($ctx.Length -gt 16000) {
        $ctx = $ctx.Substring(0, 16000)
        $truncated = $true
    }
    return @{ Context = $ctx; Loaded = $loaded.ToArray(); Truncated = $truncated }
}

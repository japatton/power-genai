function Get-GenAISystemPrompt {
    <#
    .SYNOPSIS
        Composes the standing system prompt: project context (POWERGENAI.md) then the active role.
    .DESCRIPTION
        Returns '' when neither source is set. The standing prompt is prepended to OUTBOUND
        messages per turn (never trimmed, never stored in history) - distinct from /context,
        which appends system turns INTO history.
    .EXAMPLE
        $sys = Get-GenAISystemPrompt
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()

    $parts = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace([string]$script:genAIProjectContext)) {
        $parts.Add([string]$script:genAIProjectContext)
    }
    if ($script:genAIActiveRole -and -not [string]::IsNullOrWhiteSpace([string]$script:genAIActiveRole.System)) {
        $parts.Add([string]$script:genAIActiveRole.System)
    }
    return ($parts -join "`n`n")
}

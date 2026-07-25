function Get-GenAISystemPrompt {
    <#
    .SYNOPSIS
        Composes the standing system prompt: project context (POWERGENAI.md), then the memory
        index, then the active role.
    .DESCRIPTION
        Returns '' when none of the three sources are set. The standing prompt is prepended to
        OUTBOUND messages per turn (never trimmed, never stored in history) - distinct from
        /context, which appends system turns INTO history. The memory index is inserted between
        project context and the role so remembered facts inform the persona rather than being
        appended after it.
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
    # Memory index (capped in Format-GenAIMemoryIndex, cached by Import-GenAIMemoryStore). Placed
    # before the role so the persona's instructions are the last thing the model reads.
    if (-not [string]::IsNullOrWhiteSpace([string]$script:GenAIMemoryIndex)) {
        $parts.Add([string]$script:GenAIMemoryIndex)
    }
    if ($script:genAIActiveRole -and -not [string]::IsNullOrWhiteSpace([string]$script:genAIActiveRole.System)) {
        $parts.Add([string]$script:genAIActiveRole.System)
    }
    return ($parts -join "`n`n")
}

function Get-GenAISystemPrompt {
    <#
    .SYNOPSIS
        Composes the standing system prompt: project context (POWERGENAI.md), then the memory
        index, then the recalled-memory block for this turn, then the active role.
    .DESCRIPTION
        Returns '' when none of the four sources are set. This is the part the USER configured;
        what is actually sent is Get-GenAIOutboundSystemPrompt, which puts Get-GenAIBasePrompt in
        front of it. The standing prompt is prepended to
        OUTBOUND messages per turn (never trimmed, never stored in history) - distinct from
        /context, which appends system turns INTO history. The memory index and recalled block are
        inserted between project context and the role so remembered facts inform the persona rather
        than being appended after it. The recalled block is computed per-turn by
        Update-GenAIRecallBlock into module state (not a parameter here - see that function's
        .DESCRIPTION for why).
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
    # Recalled fact bodies for THIS turn (computed by Update-GenAIRecallBlock, capped in
    # Format-GenAIRecalledMemory). After the index so the model sees what exists before what is
    # quoted in full, and before the role so the persona's instructions stay last.
    if (-not [string]::IsNullOrWhiteSpace([string]$script:GenAIRecalledBlock)) {
        $parts.Add([string]$script:GenAIRecalledBlock)
    }
    if ($script:genAIActiveRole -and -not [string]::IsNullOrWhiteSpace([string]$script:genAIActiveRole.System)) {
        $parts.Add([string]$script:genAIActiveRole.System)
    }
    return ($parts -join "`n`n")
}

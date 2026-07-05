function Test-GenAIClaudeModel {
    <#
    .SYNOPSIS
        True when a model id is a claude-family id the claude CLI understands.
    .DESCRIPTION
        The single source of truth for "will `claude --model <id>` accept this": a claude-family
        alias (sonnet/opus/haiku/fable) or an explicit `claude-*` id. Non-claude gateway ids (e.g.
        gemini-3.1-pro-preview) return $false. Used by Resolve-GenAIClaudeModel (which model to forward
        to the claude provider) and Get-GenAIFeatureCritique (the /buildfeature critique model on the
        cli provider). Pure; null/blank -> $false.
    .PARAMETER Id
        The model id to test.
    .EXAMPLE
        if (Test-GenAIClaudeModel -Id $script:genAIActiveModel) { ... }
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Id)
    return [bool]([string]$Id -match '^(sonnet|opus|haiku|fable|claude-)')
}

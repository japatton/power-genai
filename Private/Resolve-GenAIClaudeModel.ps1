function Resolve-GenAIClaudeModel {
    <#
    .SYNOPSIS
        Pick the claude CLI --model argument, never returning empty.
    .DESCRIPTION
        The claude provider must always pass an explicit --model so it never rides the CLI's own
        configured default (which can be a rate-limited model, e.g. Fable 5). Resolution order:
        the first Candidate that is a claude-family id (the in-session /model selection, then any
        caller-passed model); else $env:POWERGENAI_CLAUDE_MODEL when it is claude-family; else the
        safe literal default 'sonnet'. Callers pass the gateway constant (e.g. gemini-3.1-pro-preview)
        among the candidates - it is simply skipped as non-claude. Pure aside from reading the env var.
    .PARAMETER Candidate
        Ordered model-id candidates, most-preferred first (nulls/blanks/non-claude ids are skipped).
    .EXAMPLE
        $m = Resolve-GenAIClaudeModel -Candidate @($script:genAIActiveModel, $Model)
    .NOTES
        PowerShell 7.6+. Private (not exported). The claude family is sonnet/opus/haiku/fable or any
        explicit claude-* id; POWERGENAI_CLAUDE_MODEL lets a dev set a persistent default without /model.
    #>
    [CmdletBinding()]
    param([string[]]$Candidate)

    $claudeModelPattern = '^(sonnet|opus|haiku|fable|claude-)'
    foreach ($c in @($Candidate)) {
        if ([string]$c -match $claudeModelPattern) { return [string]$c }
    }
    $envModel = [string]$env:POWERGENAI_CLAUDE_MODEL
    if ($envModel -match $claudeModelPattern) { return $envModel }
    return 'sonnet'
}

function Get-GenAIEffectiveModel {
    <#
    .SYNOPSIS
        The model id that will ACTUALLY be sent to the active provider - the one to display and log.
    .DESCRIPTION
        The gateway's default model id is not universally meaningful. Providers that resolve models
        differently rewrite it before the call: the `claude` CLI provider runs candidates through
        Resolve-GenAIClaudeModel, which skips non-claude-family ids and falls back to 'sonnet'.

        Before this existed, the display path never consulted that resolver. Start-GenAIChat's
        -Model parameter defaults to (Get-GenAIDefaultModel) - the gateway constant - and that value
        went to the banner, the header and the headless JSON 'model' field, while the CLI was
        invoked with something else entirely. The two disagreed BY CONSTRUCTION for any provider
        that resolves models differently from the gateway.

        That is worse than cosmetic once anything logs or parses the output: "which model answered
        this" is precisely the field an accredited environment cannot have wrong.

        Call this anywhere a model id is SHOWN or RECORDED. The provider-specific resolvers stay
        where they are; this is the one place that asks the right one.
    .PARAMETER Model
        The candidate model, usually the caller's -Model or the gateway default.
    .EXAMPLE
        $shown = Get-GenAIEffectiveModel -Model $Model
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: reads module state, calls nothing outward.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $false)][AllowEmptyString()][string]$Model)

    # The in-session /model selection outranks the parameter, exactly as it does at call time in
    # Invoke-GenAIBuildCall - otherwise the display would disagree with the call for the second
    # reason instead of the first.
    # The @() around the WHOLE pipeline is load-bearing: Where-Object returns a SCALAR when one
    # element survives, and indexing a scalar string with [0] yields its first CHARACTER - this
    # returned 'g' instead of 'gemini-3.1-pro-preview' until a test caught it. Same collection-return
    # convention the memory helpers follow.
    $candidates = @(@($script:genAIActiveModel, $Model) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        return (Resolve-GenAIClaudeModel -Candidate $candidates)
    }
    if ($candidates.Count -gt 0) { return [string]$candidates[0] }
    return (Get-GenAIDefaultModel)
}

function global:Get-GenAIFastModel {
    <#
    .SYNOPSIS
        Returns the model id used for fast/cheap auxiliary calls (e.g. the /buildfeature critique).
    .DESCRIPTION
        Reads the GENAI_FAST_MODEL environment variable (e.g. 'gemini-3.5-fast'); when unset or
        blank, falls back to (Get-GenAIDefaultModel) so auxiliary calls always have a valid model
        without hardcoding one (golden rule: no hardcoded model ids).
    .EXAMPLE
        $model = Get-GenAIFastModel
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
        Declared global: like Get-GenAIDefaultModel so generated global-scope features resolve it.
    #>
    [CmdletBinding()]
    param()
    if (-not [string]::IsNullOrWhiteSpace($env:GENAI_FAST_MODEL)) { return $env:GENAI_FAST_MODEL }
    return (Get-GenAIDefaultModel)
}

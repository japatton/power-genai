function global:Get-GenAIDefaultModel {
    <#
    .SYNOPSIS
        Returns the default model id used for all PowerGenAI gateway calls.
    .DESCRIPTION
        Single source of truth for the default model — every -Model parameter defaults to this, so
        bumping the model for the whole CLI is a one-line change here. Declared global: so it
        resolves from module-scoped functions and from `function global:` commands, and survives
        /reload (which re-sources Private\*.ps1).
    .EXAMPLE
        $body = @{ model = (Get-GenAIDefaultModel); messages = @(@{ role='user'; content='hi' }) }
    .NOTES
        Windows PowerShell 5.1. Private (not exported). The value is a real genai.mil model id, not branding.
    #>
    'gemini-3.1-pro-preview'
}

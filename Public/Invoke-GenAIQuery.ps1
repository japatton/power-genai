function Invoke-GenAIQuery {
    <#
    .SYNOPSIS
        Sends a single one-off prompt to the gateway and prints the formatted reply.
    .DESCRIPTION
        A stateless helper (no conversation history) for quick scripted queries. Not registered as
        a slash command — call it from scripts or the console.
    .PARAMETER Prompt
        The user prompt text.
    .PARAMETER Model
        Model id to use; defaults to (Get-GenAIDefaultModel).
    .EXAMPLE
        Invoke-GenAIQuery -Prompt "Summarize TLS 1.3 in two sentences."
    .NOTES
        Windows PowerShell 5.1. Public helper (not slash-registered).
    #>
    param ([string]$Prompt, [string]$Model = (Get-GenAIDefaultModel))
    $body = @{ model = $Model; messages = @( @{ role = "user"; content = $Prompt } ) }
    $result = Invoke-GenAIRestCall -Endpoint "chat/completions" -Method "Post" -Body $body
    Format-AIResponse -Text $result.choices[0].message.content
}

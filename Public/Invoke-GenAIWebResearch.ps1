function Invoke-GenAIWebResearch {
    <#
    .SYNOPSIS
        Builds an AI research prompt for a topic (the /research command).
    .DESCRIPTION
        Returns a prompt string; it does NOT call the gateway. As a 'Prompt'-type command, the
        dispatcher sends the returned string to the AI as the next turn.
    .PARAMETER Topic
        The subject to research.
    .EXAMPLE
        Invoke-GenAIWebResearch -Topic "PowerShell 5.1 module manifests"
    .NOTES
        Windows PowerShell 5.1. Registered as the /research slash command (Type 'Prompt').
    #>
    param ([Parameter(Mandatory=$true)][string]$Topic)
    return "Act as an expert research assistant. Provide a highly detailed, structured summary on the latest information regarding: $Topic"
}

Register-GenAISlashCommand -Name "research" -Description "Research a topic (e.g. /research PowerShell AI)" -Type "Prompt" -Action {
    param($CommandInput)
    return Invoke-GenAIWebResearch -Topic $CommandInput
}

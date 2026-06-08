function Invoke-GenAICommandVet {
    <#
    .SYNOPSIS
        Builds a prompt asking the AI to explain and risk-assess a command WITHOUT running it (the /vet-command command).
    .DESCRIPTION
        The safe complement to /run: returns a prompt that asks the model to explain a pasted command
        step by step and assess its risk, explicitly without executing it. The command text is scrubbed
        with Protect-GenAISensitiveText first. As a 'Prompt' command, the REPL sends the returned string
        to the AI; nothing is executed locally.
    .PARAMETER CommandInput
        The command text to vet.
    .EXAMPLE
        /vet-command Remove-Item C:\Data -Recurse -Force
    .NOTES
        Windows PowerShell 5.1. Registered as /vet-command (Type 'Prompt'). Never executes the input.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    if ([string]::IsNullOrWhiteSpace($CommandInput)) {
        return 'The user invoked /vet-command with no command. Briefly explain the usage: "/vet-command <command>" asks you to explain and risk-assess a command without running it.'
    }

    $safe = Protect-GenAISensitiveText -Text $CommandInput
    return @"
You are a security-conscious PowerShell/Windows expert. Explain exactly what the following command does, step by step, WITHOUT running it. Then assess its risk: what it changes, what data it touches, any destructive or irreversible actions, and any signs of obfuscation or malicious intent. If warranted, suggest a safer alternative. Analyze only - do not execute anything.

Command:
$safe
"@
}

Register-GenAISlashCommand -Name 'vet-command' -Description 'Explain and risk-assess a command with the AI WITHOUT running it' -Type 'Prompt' -Action {
    param($CommandInput)
    Invoke-GenAICommandVet -CommandInput $CommandInput
}

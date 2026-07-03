function Build-GenAIVerifyFixInstruction {
    <#
    .SYNOPSIS
        Composes the instruction that asks the model to fix code so the verify command passes (pure).
    .DESCRIPTION
        Pure string builder. Combines the task goal, the step just applied, the human-fixed verify command,
        and its (already truncated + redacted) failure output. The model is asked for FILE CHANGES only -
        it never authors or runs a command.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Goal,
        [Parameter(Mandatory = $true)][string]$StepDescription,
        [Parameter(Mandatory = $true)][string]$VerifyCommand,
        [Parameter(Mandatory = $true)][string]$VerifyOutput
    )
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('Overall task goal: ' + $Goal)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('You just applied this step: ' + $StepDescription)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('The verify command `' + $VerifyCommand + '` FAILED with this output:')
    [void]$sb.AppendLine($VerifyOutput)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Fix the code so the verify command passes. Return ONLY the file changes; do not run or propose any command.')
    return $sb.ToString()
}

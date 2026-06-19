function Invoke-GenAINativeCommand {
    <#
    .SYNOPSIS
        Runs a human-typed PowerShell command line locally (the /run command and the ! prefix).
    .DESCRIPTION
        Executes the given command with Invoke-Expression and emits its output to the pipeline (the
        caller displays it, e.g. | Out-Host). Reachable two ways: the /run slash command and the
        '!' prefix in the chat loop.
    .PARAMETER CommandLine
        The PowerShell command text to run (without the leading '!').
    .EXAMPLE
        Invoke-GenAINativeCommand -CommandLine "Get-ChildItem -File"
    .NOTES
        PowerShell 7.6+. SECURITY (IL5): only ever pass HUMAN-typed input — never feed
        model/AI output here, as that would turn prompt-injection into local code execution. Runs
        in this function's scope, so variable assignments do NOT persist between calls; use a real
        PowerShell session for stateful work.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingInvokeExpression', '',
        Justification = 'By design: /run and ! execute ONLY human-typed input (never model output). Documented IL5 control.')]
    param([string]$CommandLine, [string]$WorkingDirectory)

    if ([string]::IsNullOrWhiteSpace($CommandLine)) {
        Write-Host "Usage: /run <PowerShell command>   (or  !<command> )" -ForegroundColor Yellow
        return
    }

    $pushed = $false
    try {
        if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory) -and (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) {
            Push-Location -LiteralPath $WorkingDirectory; $pushed = $true
        }
        Invoke-Expression -Command $CommandLine
    } catch {
        Write-Host ("• Command error: " + $_.Exception.Message) -ForegroundColor Red
    } finally {
        if ($pushed) { Pop-Location }
    }
}

Register-GenAISlashCommand -Name 'run' -Description 'Run a native PowerShell command locally (e.g. /run Get-Date)' -Type 'Action' -Action {
    param($CommandInput)
    Invoke-GenAINativeCommand -CommandLine $CommandInput -WorkingDirectory $script:genAISessionWorkingDir
}

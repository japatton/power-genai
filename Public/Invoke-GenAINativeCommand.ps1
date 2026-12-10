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

    # One line only. The input row can now hold a multi-line paste, of which the box shows five rows;
    # executing it would run text the human may never have seen. Before multi-line input existed
    # this could not happen (only the first line of a paste reached here), so refusing removes
    # nothing - and a script belongs in a file anyway.
    $commandLines = @(($CommandLine -split "\r?\n") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($commandLines.Count -gt 1) {
        Write-Host ("• Not run: ! and /run take one line and this input has {0}. Nothing was executed. To run a script, save it to a file and run the file." -f $commandLines.Count) -ForegroundColor Yellow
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
